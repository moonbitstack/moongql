///|
/// Run a subscription operation and collect its ordered response payloads.
///
/// A thin wrapper over `create_source_event_stream`: a `RequestError` collapses
/// to a single `{ errors }` response (the flat shape callers without a streaming
/// transport expect), and an `EventStream` is returned as-is. `variables`,
/// `operation_name`, `root_value` and `context` mirror `execute`.
pub fn execute_subscription(
  schema : @schema.Schema,
  resolvers : Resolvers,
  subscribers : Subscribers,
  query : String,
  variables~ : Map[String, Json] = Map([]),
  operation_name? : String,
  root_value~ : Json = Json::null(),
  context~ : Json = Json::null(),
) -> Array[Json] {
  match
    create_source_event_stream(
      schema,
      resolvers,
      subscribers,
      query,
      variables~,
      operation_name?,
      root_value~,
      context~,
    ) {
    RequestError(errs) => [build_response(None, errs)]
    EventStream(payloads) => payloads
  }
}

///|
/// Register a *live* source for the root subscription field `field_name` on
/// `type_name`: one that hands back a `Stream` whose events arrive while the
/// subscription is open. A source registered this way is preferred over a
/// materialised one, so a schema can offer both — a list of events for a test,
/// a real feed in production.
pub fn Subscribers::stream(
  self : Subscribers,
  type_name : String,
  field_name : String,
  source : (ResolveInfo) -> Stream raise FieldError,
) -> Unit {
  self.streams[type_name + "." + field_name] = source
}

///|
/// An established subscription over a live source. `next` answers the next
/// response payload, or `None` when the source ended; `close` stops the source.
///
/// Establishing one parses, validates and coerce exactly as `execute_subscription`
/// does, so a request that could never work is refused with its errors before any
/// stream is opened — which is what lets a transport answer a single `error`
/// message instead of an empty `next` run.
pub struct Live {
  next_payload : async () -> Json?
  stop : () -> Unit
}

///|
/// The next payload of the subscription, or `None` when the source has ended.
pub async fn Live::next(self : Live) -> Json? {
  let f = self.next_payload
  f()
}

///|
/// Stop the subscription: the source is closed and a pending `next` answers `None`.
pub fn Live::close(self : Live) -> Unit {
  let stop = self.stop
  stop()
}

///|
/// Establish a subscription over a live source, ready to be pumped event by
/// event. The left side is the request failure a client should receive instead of
/// a stream; the right side is the stream of payloads.
pub fn subscribe_live(
  schema : @schema.Schema,
  resolvers : Resolvers,
  subscribers : Subscribers,
  query : String,
  variables~ : Map[String, Json] = Map([]),
  operation_name? : String,
  root_value~ : Json = Json::null(),
  context~ : Json = Json::null(),
  limits~ : Limits = limits,
) -> Result[Live, Array[@lang.GqlError]] {
  let (fragments, vars, prepared) = match
    run_prepare(schema, query, variables, operation_name) {
    Ok(p) => p
    Err(errs) => return Err(errs)
  }
  if !(prepared.operation.operation is Subscription) {
    return Err([
      @lang.GqlError::at(
        "subscribe requires a subscription operation",
        prepared.operation.pos,
      ),
    ])
  }
  let root_type = match schema.type_by_name(prepared.root_type) {
    Some(t) => t
    None =>
      return Err([
        @lang.GqlError::msg(
          "Root type '" + prepared.root_type + "' is not defined",
        ),
      ])
  }
  let exec = Exec::state(schema, resolvers, fragments, vars, context)
  let keys : Array[String] = []
  let groups : Map[String, Array[@lang.QueryField]] = Map([])
  exec.collect_fields(
    root_type,
    prepared.operation.selection_set,
    Map([]),
    keys,
    groups,
  )
  if keys.length() != 1 {
    return Err([
      @lang.GqlError::at(
        "Subscription operation must select exactly one root field",
        prepared.operation.pos,
      ),
    ])
  }
  let key = keys[0]
  let group = match groups.get(key) {
    Some(g) => g
    None => return Err([@lang.GqlError::msg("internal: missing group")])
  }
  let root_field = group[0]
  if @schema.is_meta_field(root_field.name) {
    return Err([
      @lang.GqlError::at(
        "Introspection field '" +
        root_field.name +
        "' cannot be a subscription root",
        root_field.pos,
      ),
    ])
  }
  let stream_key = root_type.name + "." + root_field.name
  let info = exec.info_for(root_type, root_field, root_value, group)
  let stream = match subscribers.streams.get(stream_key) {
    Some(source) =>
      source(info) catch {
        e =>
          return Err([
            @lang.GqlError::at(field_error(e).message(), root_field.pos),
          ])
      }
    None =>
      match subscribers.map.get(stream_key) {
        Some(source) => {
          let events = source(info) catch {
            e =>
              return Err([
                @lang.GqlError::at(field_error(e).message(), root_field.pos),
              ])
          }
          let (s, sender) = Stream::channel()
          for ev in events {
            sender.send(ev) catch {
              _ => ()
            }
          }
          sender.close()
          s
        }
        None =>
          return Err([
            @lang.GqlError::at(
              "No subscription source registered for '" + stream_key + "'",
              root_field.pos,
            ),
          ])
      }
  }
  let ftype = match exec.field_type_of(root_type, root_field.name) {
    Some(t) => t
    None => NonNull(Scalar("String"))
  }
  Ok({
    next_payload: async fn() {
      let event = stream.next() catch { _ => return None }
      match event {
        None => None
        Some(ev) => {
          let sub = Exec::state(schema, resolvers, fragments, vars, context)
          let data = match
            sub.complete_async(ftype, ev, group, [Json(key)], limits) {
            Value(v) => v
            Bubbled => Json::null()
          }
          let m : Map[String, Json] = Map([])
          m[key] = data
          Some(build_response(Some(Json(m)), sub.errors))
        }
      }
    },
    stop: () => stream.close(),
  })
}
