///|
/// Resolve a field's raw value asynchronously: a resolver registered with
/// `field_async` first, then one registered with `field`, then the default
/// resolver — the synchronous engine's order, with the shape that waits in
/// front. A refusal is recorded at the field's path and leaves null.
async fn Exec::resolve_raw_async(
  self : Exec,
  obj : @schema.ObjectType,
  field : @lang.QueryField,
  info : ResolveInfo,
  path : Array[Json],
) -> Json {
  let name = field.name
  if name == "__typename" {
    return Json(obj.name)
  }
  let key = obj.name + "." + name
  match self.pre_field(key, info) {
    Some(e) => {
      self.add_field_error(e, path, field.pos)
      return Json::null()
    }
    None => ()
  }
  match self.resolvers.async_map.get(key) {
    Some(resolver) =>
      resolver(info) catch {
        e => {
          self.add_field_error(field_error(e), path, field.pos)
          Json::null()
        }
      }
    None =>
      match self.resolvers.map.get(key) {
        Some(resolver) =>
          resolver(info) catch {
            e => {
              self.add_field_error(field_error(e), path, field.pos)
              Json::null()
            }
          }
        None => self.default_raw(obj, field, info)
      }
  }
}

///|
/// One element of a list, completed in an executor of its own so that the errors
/// and deferrals it produces can be merged in index order however the elements
/// were scheduled — the same arrangement a field group uses.
async fn Exec::complete_item(
  self : Exec,
  inner : @schema.GqlType,
  item : Json,
  fields : Array[@lang.QueryField],
  path : Array[Json],
  limits : Limits,
) -> Outcome {
  let sub = Exec::state(
    self.schema,
    self.resolvers,
    self.fragments,
    self.variables,
    self.ctx,
    ids=self.ids,
  )
  match sub.complete_async(inner, item, fields, path, limits) {
    Value(value) =>
      { value, errors: sub.errors, pending: sub.pending, bubble: false, }
    Bubbled =>
      {
        value: Json::null(),
        errors: sub.errors,
        pending: sub.pending,
        bubble: true,
      }
  }
}

///|
/// CompleteValue (GraphQL spec §6.4.3), asynchronously: a non-null position that
/// comes back null bubbles, lists complete element-wise and may be streamed,
/// leaves serialise, and composite values recurse into their sub-selection.
async fn Exec::complete_async(
  self : Exec,
  ftype : @schema.GqlType,
  value : Json,
  fields : Array[@lang.QueryField],
  path : Array[Json],
  limits : Limits,
) -> Done {
  let pos = fields[0].pos
  match ftype {
    NonNull(inner) =>
      match self.complete_async(inner, value, fields, path, limits) {
        Value(v) =>
          if v is Null {
            self.add_error(
              "Cannot return null for non-nullable field", path, pos,
            )
            Bubbled
          } else {
            Value(v)
          }
        Bubbled => Bubbled
      }
    ListOf(inner) =>
      match value {
        Null => Value(Json::null())
        Array(items) => {
          let streamed = if limits.max_stream > 0 {
            stream_of(fields[0].directives, self.variables)
          } else {
            None
          }
          let cut = match streamed {
            Some((_, initial)) =>
              if initial < 0 {
                0
              } else if initial > items.length() {
                items.length()
              } else {
                initial
              }
            None => items.length()
          }
          // The elements of a list are as independent as the fields of a
          // selection set (§6.4.3 completes each one on its own), so they are
          // completed concurrently and merged back in index order. That is also
          // what lets a field resolver batch across the elements of a list it
          // cannot see: each element is a task that can queue its key while its
          // siblings do the same.
          let done : Array[Outcome] = if cut > 1 && limits.max_concurrency > 1 {
            let tasks : Array[async () -> Outcome] = []
            for i in 0..<cut {
              let ipath = path.copy()
              ipath.push(Json(i))
              let item = items[i]
              tasks.push(async fn() {
                self.complete_item(inner, item, fields, ipath, limits)
              })
            }
            @async.all(tasks, max_concurrent=limits.max_concurrency)
          } else {
            let out : Array[Outcome] = []
            for i in 0..<cut {
              let ipath = path.copy()
              ipath.push(Json(i))
              out.push(
                self.complete_item(inner, items[i], fields, ipath, limits),
              )
            }
            out
          }
          let out : Array[Json] = []
          let mut bubbled = false
          for d in done {
            for e in d.errors {
              self.errors.push(e)
            }
            for p in d.pending {
              self.pending.push(p)
            }
            if d.bubble {
              bubbled = true
              break
            }
            out.push(d.value)
          }
          if bubbled {
            Bubbled
          } else {
            match streamed {
              Some((label, initial)) =>
                // A `@stream` whose initial count is larger than the list has
                // nothing left to postpone, so it collapses into a plain list.
                // Asking for the whole list by its exact length still opens a
                // stream: the pending then delivers no items and closes.
                if initial <= items.length() {
                  self.pending.push(
                    self.stream_pending(
                      inner, items, fields, path, cut, label, limits,
                    ),
                  )
                }
              None => ()
            }
            Value(Json(out))
          }
        }
        _ => {
          self.add_error("Expected a list value", path, pos)
          Value(Json::null())
        }
      }
    Scalar(name) => Value(self.serialize_leaf(name, value))
    Named(name) =>
      if self.is_leaf_type(name) {
        Value(self.serialize_leaf(name, value))
      } else {
        match value {
          Null => Value(Json::null())
          _ =>
            if self.schema.union_by_name(name) is Some(u) {
              match self.union_member(u, value, path, pos) {
                Some(obj) =>
                  self.execute_selection_set_async(
                    obj,
                    merge_subselections(fields),
                    value,
                    path,
                    true,
                    limits,
                  )
                None => Value(Json::null())
              }
            } else {
              match self.output_type(name) {
                Some(decl) =>
                  match self.concrete_type(decl, value, path, pos) {
                    Some(obj) =>
                      self.execute_selection_set_async(
                        obj,
                        merge_subselections(fields),
                        value,
                        path,
                        true,
                        limits,
                      )
                    None => Value(Json::null())
                  }
                None => {
                  self.add_error(
                    "Unknown output type '" + name + "'",
                    path,
                    pos,
                  )
                  Value(Json::null())
                }
              }
            }
        }
      }
  }
}
