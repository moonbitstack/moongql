///|
/// Execute a top-level selection set asynchronously, absorbing a bubble that
/// reaches the root into a null `data`. Mutation roots are serial (§6.2.3);
/// query and subscription roots are not.
async fn Exec::run_root_async(
  self : Exec,
  root_type : @schema.ObjectType,
  operation : @lang.OperationType,
  selections : Array[@lang.Selection],
  root_value : Json,
  limits : Limits,
) -> Json {
  let concurrent = !(operation is Mutation)
  match
    self.execute_selection_set_async(
      root_type,
      selections,
      root_value,
      [],
      concurrent,
      limits,
    ) {
    Value(v) => v
    Bubbled => Json::null()
  }
}

///|
/// A response payload: `{ data, errors?, extensions?, hasNext? }`. `hasNext` is
/// present only when the response is delivered in pieces.
fn payload(
  data : Json?,
  errors : Array[@lang.GqlError],
  extensions : Map[String, Json],
  has_next : Bool?,
  pending~ : Array[Json] = [],
) -> Json {
  let entries : Array[(String, Json)] = []
  match data {
    Some(d) => entries.push(("data", d))
    None => ()
  }
  let errs : Array[Json] = []
  for e in errors {
    errs.push(e.to_json())
  }
  if errs.length() > 0 {
    entries.push(("errors", Json(errs)))
  }
  if !extensions.is_empty() {
    entries.push(("extensions", Json(extensions)))
  }
  if !pending.is_empty() {
    entries.push(("pending", Json(pending)))
  }
  match has_next {
    Some(h) => entries.push(("hasNext", Json(h)))
    None => ()
  }
  jobj(entries)
}

///|
/// The part of a request both asynchronous entry points do before executing:
/// parse, validate, choose the operation, coerce the variables. The right side is
/// a request-level failure — no operation ever started, so the response carries
/// errors and no `data`.
fn run_prepare(
  schema : @schema.Schema,
  query : String,
  variables : Map[String, Json],
  operation_name : String?,
) -> Result[
  (Map[String, @lang.FragmentDefinition], Map[String, Json], Prepared),
  Array[@lang.GqlError],
] {
  let doc = @lang.parse(query) catch { e => return Err([@lang.refusal(e)]) }
  let verrors = @valid.validate(schema, doc)
  if verrors.length() > 0 {
    return Err(verrors)
  }
  let prepared = match select_operation(schema, doc, operation_name) {
    Ok(p) => p
    Err(e) => return Err([e])
  }
  let fragments = @lang.collect_fragments(doc)
  let var_errors : Array[@lang.GqlError] = []
  let vars = coerce_variables(
    prepared.operation,
    variables,
    fragments,
    errors=var_errors,
  )
  if var_errors.length() > 0 {
    return Err(var_errors)
  }
  Ok((fragments, vars, prepared))
}

///|
/// Number the pendings one payload announces. The first payload lists a
/// selection's deferrals before its streamed lists, which is the order the
/// reference implementation announces them in; a later payload has already put
/// its pendings in the order their work produced them, one piece of work's
/// deferrals before its streams, so it is numbered as it stands.
///
/// The ids are opaque to a client — it only joins them — but a fixed order keeps
/// two runs of the same document byte-identical, which is what the differential
/// against the reference implementation compares.
fn assign_ids(
  exec : Exec,
  pendings : Array[Pending],
  group_first~ : Bool = true,
) -> Array[Pending] {
  let ordered : Array[Pending] = []
  if group_first {
    for p in pendings {
      if p.kind is Fragment {
        ordered.push(p)
      }
    }
    for p in pendings {
      if p.kind is Items {
        ordered.push(p)
      }
    }
  } else {
    for p in pendings {
      ordered.push(p)
    }
  }
  for p in ordered {
    p.id[0] = exec.take_id()
  }
  ordered
}

///|
/// Execute a GraphQL request with resolvers that wait, delivering the response in
/// pieces when the document defers or streams work.
///
/// The payloads are, in order: the initial `{ data, pending, hasNext }` listing
/// what was postponed, then one per round of settled work. A round's payload
/// carries the `incremental` entries that came back (with the `id` of the
/// `pending` entry they fulfil), the `pending` entries the round opened, and a
/// `completed` entry per id that is now finished; the last payload answers
/// `hasNext: false`. A document that defers nothing produces exactly one payload,
/// with no `hasNext`.
///
/// A deferred fragment runs in the round that announced it, and so does a
/// deferral a deferral finds; a streamed remainder runs in the round after, since
/// the payload that announces it has nothing of it to send.
pub async fn execute_incremental(
  schema : @schema.Schema,
  resolvers : Resolvers,
  query : String,
  variables~ : Map[String, Json] = Map([]),
  operation_name? : String,
  root_value~ : Json = Json::null(),
  context~ : Json = Json::null(),
  extensions~ : Map[String, Json] = Map([]),
  limits~ : Limits = limits,
) -> Array[Json] {
  let (fragments, vars, prepared) = match
    run_prepare(schema, query, variables, operation_name) {
    Ok(p) => p
    Err(errs) => return [payload(None, errs, extensions, None)]
  }
  let root_type = match schema.type_by_name(prepared.root_type) {
    Some(t) => t
    None =>
      return [
        payload(
          None,
          [
            @lang.GqlError::msg(
              "Root type '" + prepared.root_type + "' is not defined",
            ),
          ],
          extensions,
          None,
        ),
      ]
  }
  let exec = Exec::state(schema, resolvers, fragments, vars, context)
  let data = exec.run_root_async(
    root_type,
    prepared.operation.operation,
    prepared.operation.selection_set,
    root_value,
    limits,
  )
  let mut round = assign_ids(exec, exec.pending)
  let announced : Array[Json] = []
  for p in round {
    announced.push(pending_json(p))
  }
  let out : Array[Json] = [
    payload(
      Some(data),
      exec.errors,
      extensions,
      if round.is_empty() {
        None
      } else {
        Some(true)
      },
      pending=announced,
    ),
  ]
  while !round.is_empty() {
    // One payload carries everything that is ready at the same moment: the
    // deferrals of this round together, or — once no deferral is left — every
    // streamed list of the round together. A deferral is ready as soon as the
    // payload before it went out; a streamed list needs one more turn, because
    // what it carries is its items. That is the shape the reference
    // implementation produces, and a client sees one message per moment.
    let defers : Array[Pending] = []
    let streams : Array[Pending] = []
    for p in round {
      if p.kind is Fragment {
        defers.push(p)
      } else {
        streams.push(p)
      }
    }
    let batch : Array[Pending] = if !defers.is_empty() {
      defers
    } else {
      streams
    }
    let waiting : Array[Pending] = if !defers.is_empty() { streams } else { [] }
    // The entries are assembled once the ids are handed out: a deferral a
    // deferral opens is numbered after it has already run.
    let bodies : Array[(Pending, Array[(String, Json)], Array[Json])] = []
    let finished : Array[(Pending, Array[Json])] = []
    let opened : Array[Pending] = []
    let mut work = batch
    // A deferral a deferral opens is settled in this payload too; a stream it
    // opens waits for the payload after, whose items are what it carries.
    while !work.is_empty() {
      let jobs : Array[async () -> PendingDone] = []
      for p in work {
        jobs.push(p.run)
      }
      let settled = @async.all(jobs, max_concurrent=limits.max_concurrency)
      let again : Array[Pending] = []
      for i, d in settled {
        let p = work[i]
        let errs : Array[Json] = []
        for e in d.errors {
          errs.push(e.to_json())
        }
        match d.entry {
          Some(body) => {
            bodies.push((p, body, errs))
            // The id is listed as completed in the same payload that carries its
            // result: `incremental` says what arrived, `completed` says the
            // pending is closed.
            finished.push((p, []))
          }
          None => finished.push((p, errs))
        }
        for q in d.pending {
          opened.push(q)
          if q.kind is Fragment {
            again.push(q)
          }
        }
      }
      work = again
    }
    let fresh = assign_ids(exec, opened, group_first=false)
    let incremental : Array[Json] = []
    for body in bodies {
      let parts : Array[(String, Json)] = [("id", Json(body.0.id[0]))]
      for part in body.1 {
        parts.push(part)
      }
      if body.2.length() > 0 {
        parts.push(("errors", Json(body.2)))
      }
      incremental.push(jobj(parts))
    }
    let completed : Array[Json] = []
    for item in finished {
      let parts : Array[(String, Json)] = [("id", Json(item.0.id[0]))]
      if item.1.length() > 0 {
        parts.push(("errors", Json(item.1)))
      }
      completed.push(jobj(parts))
    }
    let parts : Array[(String, Json)] = []
    if !incremental.is_empty() {
      parts.push(("incremental", Json(incremental)))
    }
    if !fresh.is_empty() {
      let entries : Array[Json] = []
      for p in fresh {
        entries.push(pending_json(p))
        if p.kind is Items {
          waiting.push(p)
        }
      }
      parts.push(("pending", Json(entries)))
    }
    if !completed.is_empty() {
      parts.push(("completed", Json(completed)))
    }
    if !extensions.is_empty() {
      parts.push(("extensions", Json(extensions)))
    }
    parts.push(("hasNext", Json(!waiting.is_empty())))
    out.push(jobj(parts))
    round = waiting
  }
  out
}

///|
/// Execute a GraphQL request with resolvers that wait, answering one response.
///
/// This is `execute_incremental` with incremental delivery switched off: `@defer`
/// and `@stream` collapse to their in-line meanings, so the response is the whole
/// result in one payload, shaped exactly like `execute`'s.
pub async fn execute_async(
  schema : @schema.Schema,
  resolvers : Resolvers,
  query : String,
  variables~ : Map[String, Json] = Map([]),
  operation_name? : String,
  root_value~ : Json = Json::null(),
  context~ : Json = Json::null(),
  extensions~ : Map[String, Json] = Map([]),
  limits~ : Limits = limits,
) -> Json {
  let (fragments, vars, prepared) = match
    run_prepare(schema, query, variables, operation_name) {
    Ok(p) => p
    Err(errs) => return payload(None, errs, extensions, None)
  }
  let root_type = match schema.type_by_name(prepared.root_type) {
    Some(t) => t
    None =>
      return payload(
        None,
        [
          @lang.GqlError::msg(
            "Root type '" + prepared.root_type + "' is not defined",
          ),
        ],
        extensions,
        None,
      )
  }
  let exec = Exec::state(schema, resolvers, fragments, vars, context)
  let data = exec.run_root_async(
    root_type,
    prepared.operation.operation,
    prepared.operation.selection_set,
    root_value,
    { ..limits, max_defer: 0, max_stream: 0, },
  )
  payload(Some(data), exec.errors, extensions, None)
}
