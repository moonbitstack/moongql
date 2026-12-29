///|
/// The postponed work of a `@stream`ed list: the items after the initial count,
/// completed as one entry. A client that asked for the first N items receives the
/// rest in one `items` array, which is what keeps a streamed list from turning
/// into one payload per row; a list longer than `Limits.max_stream` is cut into
/// successive pendings rather than truncated.
fn Exec::stream_pending(
  self : Exec,
  inner : @schema.GqlType,
  items : Array[Json],
  fields : Array[@lang.QueryField],
  path : Array[Json],
  from : Int32,
  label : String?,
  limits : Limits,
) -> Pending {
  let stop = if items.length() - from > limits.max_stream {
    from + limits.max_stream
  } else {
    items.length()
  }
  let rest = if stop < items.length() {
    Some(self.stream_pending(inner, items, fields, path, stop, label, limits))
  } else {
    None
  }
  let run = async fn() {
    let sub = Exec::state(
      self.schema,
      self.resolvers,
      self.fragments,
      self.variables,
      self.ctx,
      ids=self.ids,
    )
    let out : Array[Json] = []
    for i in from..<stop {
      let ipath = path.copy()
      ipath.push(Json(i))
      let value = match
        sub.complete_async(inner, items[i], fields, ipath, limits) {
        Value(v) => v
        Bubbled => Json::null()
      }
      out.push(value)
    }
    // The children this piece of work opened, in the order the announcement
    // reads them: the deferrals they contain, then the streams.
    let later : Array[Pending] = []
    for p in sub.pending {
      if p.kind is Fragment {
        later.push(p)
      }
    }
    match rest {
      Some(p) => later.push(p)
      None => ()
    }
    for p in sub.pending {
      if p.kind is Items {
        later.push(p)
      }
    }
    // A remainder with nothing left in it closes the pending without an entry,
    // so the payload that announces it is answered by a `completed` entry alone.
    let entry : Array[(String, Json)]? = if out.is_empty() {
      None
    } else {
      Some([("items", Json(out))])
    }
    { entry, errors: sub.errors, pending: later, }
  }
  { id: [""], path: path.copy(), label, kind: Items, run, }
}

///|
/// The postponed work of a `@defer`red fragment: its selection runs against the
/// same object, and its result is the entry's `data` at the enclosing path.
fn Exec::defer_pending(
  self : Exec,
  obj : @schema.ObjectType,
  parent : Json,
  selections : Array[@lang.Selection],
  path : Array[Json],
  label : String?,
  limits : Limits,
) -> Pending {
  let run = async fn() {
    let sub = Exec::state(
      self.schema,
      self.resolvers,
      self.fragments,
      self.variables,
      self.ctx,
      ids=self.ids,
    )
    let data = match
      sub.execute_selection_set_async(
        obj, selections, parent, path, true, limits,
      ) {
      Value(v) => v
      Bubbled => Json::null()
    }
    let entry : Array[(String, Json)] = [("data", data)]
    let children : Array[Pending] = []
    for p in sub.pending {
      if p.kind is Fragment {
        children.push(p)
      }
    }
    for p in sub.pending {
      if p.kind is Items {
        children.push(p)
      }
    }
    { entry: Some(entry), errors: sub.errors, pending: children, }
  }
  { id: [""], path: path.copy(), label, kind: Fragment, run, }
}

///|
/// A `pending` entry: the id a client joins the result by, where the result
/// belongs, and the label the document asked for.
fn pending_json(p : Pending) -> Json {
  let entries : Array[(String, Json)] = [
    ("id", Json(p.id[0])),
    ("path", Json(p.path)),
  ]
  match p.label {
    Some(l) => entries.push(("label", Json(l)))
    None => ()
  }
  jobj(entries)
}

///|
/// Execute one field group asynchronously, in an error list of its own so that
/// concurrent siblings do not interleave theirs.
async fn Exec::execute_field_async(
  self : Exec,
  obj : @schema.ObjectType,
  fields : Array[@lang.QueryField],
  parent : Json,
  path : Array[Json],
  limits : Limits,
) -> Outcome {
  let first = fields[0]
  match self.field_type_of(obj, first.name) {
    None => {
      self.add_error(
        "Cannot query field '" + first.name + "' on type '" + obj.name + "'",
        path,
        first.pos,
      )
      {
        value: Json::null(),
        errors: self.errors,
        pending: self.pending,
        bubble: false,
      }
    }
    Some(ftype) => {
      let recorded = self.errors.length()
      let info = self.info_for(obj, first, parent, fields)
      let raw = self.resolve_raw_async(obj, first, info, path)
      // A resolver that raised has its error recorded already; the null it
      // leaves behind propagates without a second one, as in graphql-js.
      if raw is Null && ftype is NonNull(_) && self.errors.length() > recorded {
        return {
          value: Json::null(),
          errors: self.errors,
          pending: self.pending,
          bubble: true,
        }
      }
      match self.complete_async(ftype, raw, fields, path, limits) {
        Value(value) => {
          let post = self.apply_exec_directives(
            first.directives,
            self.post_field(info, value),
          )
          let (final_val, failed) = self.apply_directive_handlers(
            first.directives,
            info,
            path,
            post,
          )
          {
            value: final_val,
            errors: self.errors,
            pending: self.pending,
            bubble: failed && ftype is NonNull(_),
          }
        }
        // A bubble out of a nullable field's sub-selection nulls that field and
        // stops there; only a non-null field passes it up (§6.4.3).
        Bubbled =>
          {
            value: Json::null(),
            errors: self.errors,
            pending: self.pending,
            bubble: ftype is NonNull(_),
          }
      }
    }
  }
}

///|
/// ExecuteSelectionSet (GraphQL spec §6.3), asynchronously: collect the fields,
/// hand each group to its own task, and assemble the result object in document
/// order once they are all in.
async fn Exec::execute_selection_set_async(
  self : Exec,
  obj : @schema.ObjectType,
  selections : Array[@lang.Selection],
  parent : Json,
  path : Array[Json],
  concurrent : Bool,
  limits : Limits,
) -> Done {
  let keys : Array[String] = []
  let groups : Map[String, Array[@lang.QueryField]] = Map([])
  let deferred : Array[(String?, Array[@lang.Selection])] = []
  self.collect_fields_deferred(
    obj,
    selections,
    Map([]),
    keys,
    groups,
    deferred,
    limits.max_defer > 0,
  )
  let tasks : Array[async () -> Outcome] = []
  for key in keys {
    let group = match groups.get(key) {
      Some(g) => g
      None => []
    }
    let fpath = path.copy()
    fpath.push(Json(key))
    tasks.push(async fn() {
      let sub = Exec::state(
        self.schema,
        self.resolvers,
        self.fragments,
        self.variables,
        self.ctx,
        ids=self.ids,
      )
      sub.execute_field_async(obj, group, parent, fpath, limits)
    })
  }
  let outcomes : Array[Outcome] = if concurrent && tasks.length() > 1 {
    @async.all(tasks, max_concurrent=limits.max_concurrency)
  } else {
    let out : Array[Outcome] = []
    for task in tasks {
      out.push(task())
    }
    out
  }
  let result : Map[String, Json] = Map([])
  let mut bubbled = false
  for i, key in keys {
    let o = outcomes[i]
    for e in o.errors {
      self.errors.push(e)
    }
    for p in o.pending {
      self.pending.push(p)
    }
    if o.bubble {
      bubbled = true
    }
    result[key] = o.value
  }
  // A group that answered null at a non-null position nulls this object. The
  // siblings that already ran keep their errors and lose their values.
  if bubbled {
    return Bubbled
  }
  for (label, sels) in deferred {
    self.pending.push(
      self.defer_pending(obj, parent, sels, path, label, limits),
    )
  }
  Value(Json(result))
}
