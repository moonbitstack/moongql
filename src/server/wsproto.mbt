///|
/// Release operation `id`, freeing it for reuse. Called after the operation's
/// terminating `complete` or `error` has been sent.
pub fn GqlWs::release(self : GqlWs, id : String) -> Unit {
  self.active.remove(id)
}

///|
/// The connection as a moonasgi `WebSocketHandler`, negotiating the
/// `graphql-transport-ws` subprotocol when the client offers it.
pub fn GqlWs::handler(self : GqlWs) -> @moonasgi.WebSocketHandler {
  @moonasgi.WebSocketHandler::new(
    on_connect=fn(scope) {
      if scope.subprotocols.contains("graphql-transport-ws") {
        @ws.Accept(subprotocol=Some("graphql-transport-ws"), headers=[])
      } else {
        @ws.Accept(subprotocol=None, headers=[])
      }
    },
    on_receive=fn(msg) { self.recv(msg) },
  )
}

///|
/// Build a `graphql-transport-ws` WebSocket handler for `schema` / `resolvers` /
/// `subscribers`. `root_value` and `context` are threaded to every operation the
/// way `execute` threads them. Negotiates the `graphql-transport-ws` subprotocol
/// when the client offers it.
///
/// The handler owns its connection state, so nothing can drive the protocol's
/// timers: build a `GqlWs` and take its `handler` when the server can tick.
pub fn graphql_ws_handler(
  schema : @schema.Schema,
  resolvers : @exec.Resolvers,
  subscribers : @exec.Subscribers,
  root_value~ : Json = Json::null(),
  context~ : Json = Json::null(),
) -> @moonasgi.WebSocketHandler {
  GqlWs::new(schema, resolvers, subscribers, root_value~, context~).handler()
}

///|
/// A server-to-client message `{ id?, type, payload? }` as a JSON string.
fn gql_ws_message(type_ : String, id : String?, payload : Json?) -> String {
  let entries : Array[(String, Json)] = []
  match id {
    Some(i) => entries.push(("id", Json(i)))
    None => ()
  }
  entries.push(("type", Json(type_)))
  match payload {
    Some(p) => entries.push(("payload", p))
    None => ()
  }
  @moonjson.dumps(Json(Map(entries)))
}

///|
/// Serialise a request error list as the `error` message's payload — a JSON array
/// of GraphQL error objects.
fn gql_ws_errors_json(errors : Array[@lang.GqlError]) -> Json {
  let arr : Array[Json] = []
  for e in errors {
    arr.push(e.to_json())
  }
  Json(arr)
}

///|
/// The context an operation on this connection runs with: the configured context
/// value, carrying the `connection_init` payload under `connectionParams` so a
/// resolver can read the credentials the client connected with. A context that is
/// not an object has nothing to merge into and is passed through unchanged.
fn GqlWs::op_context(self : GqlWs) -> Json {
  if self.params is Null {
    return self.context
  }
  match self.context {
    Object(m) => {
      let merged : Map[String, Json] = Map([])
      for k, v in m {
        merged[k] = v
      }
      merged["connectionParams"] = self.params
      Json(merged)
    }
    Null => Json(Map([("connectionParams", self.params)]))
    other => other
  }
}

///|
/// Handle one text frame, returning the frames to send back. Parses the control
/// message and dispatches on its `type`.
fn GqlWs::recv_text(self : GqlWs, text : String) -> Array[@moonasgi.WsSend] {
  let json = @moonjson.loads(text, flavor=@moonjson.strict) catch {
    _ => return [@ws.Close(code=4400, reason="invalid JSON")]
  }
  let obj = match json {
    Object(m) => m
    _ => return [@ws.Close(code=4400, reason="message must be an object")]
  }
  let mtype = match obj.get("type") {
    Some(String(s)) => s
    _ => return [@ws.Close(code=4400, reason="message is missing 'type'")]
  }
  match mtype {
    "connection_init" =>
      if self.initialized {
        [@ws.Close(code=4429, reason="Too many initialisation requests")]
      } else {
        self.initialized = true
        self.params = match obj.get("payload") {
          Some(p) => p
          None => Json::null()
        }
        [@ws.SendText(gql_ws_message("connection_ack", None, None))]
      }
    "ping" => [@ws.SendText(gql_ws_message("pong", None, obj.get("payload")))]
    "pong" => []
    // The client wants to stop an operation. A pull source has already finished,
    // so there is nothing to cancel — but the id it was running under is now free.
    "complete" => {
      match obj.get("id") {
        Some(String(i)) => self.release(i)
        _ => ()
      }
      []
    }
    "subscribe" => self.subscribe(obj)
    _ => [@ws.Close(code=4400, reason="invalid message type: " + mtype)]
  }
}

///|
/// Handle a `subscribe` message: authorise, claim the id, run the operation, and
/// map the outcome to `next`* + `complete` (success) or a single `error`. Either
/// way the operation is over by the time the frames go out, so the id is released.
fn GqlWs::subscribe(
  self : GqlWs,
  obj : Map[String, Json],
) -> Array[@moonasgi.WsSend] {
  if !self.initialized {
    return [@ws.Close(code=4401, reason="Unauthorized")]
  }
  let id = match obj.get("id") {
    Some(String(i)) => i
    _ => return [@ws.Close(code=4400, reason="subscribe requires an 'id'")]
  }
  if !self.claim(id) {
    return [
      @ws.Close(code=4409, reason="Subscriber for " + id + " already exists"),
    ]
  }
  let sends = self.run(id, obj)
  self.release(id)
  sends
}

///|
/// Run the operation a claimed `subscribe` message describes.
fn GqlWs::run(
  self : GqlWs,
  id : String,
  obj : Map[String, Json],
) -> Array[@moonasgi.WsSend] {
  let payload = match obj.get("payload") {
    Some(Object(p)) => p
    _ =>
      return [@ws.SendText(err_message(id, "subscribe is missing 'payload'"))]
  }
  let query = match payload.get("query") {
    Some(String(q)) => q
    _ =>
      return [
        @ws.SendText(err_message(id, "subscribe payload is missing 'query'")),
      ]
  }
  let variables : Map[String, Json] = match payload.get("variables") {
    Some(Object(v)) => v
    _ => Map([])
  }
  let operation_name : String? = match payload.get("operationName") {
    Some(String(n)) => Some(n)
    _ => None
  }
  let context = self.op_context()
  match operation_type_of(self.schema, query, operation_name) {
    Err(errs) =>
      [
        @ws.SendText(
          gql_ws_message("error", Some(id), Some(gql_ws_errors_json(errs))),
        ),
      ]
    Ok(Subscription) =>
      match
        @exec.create_source_event_stream(
          self.schema,
          self.resolvers,
          self.subscribers,
          query,
          variables~,
          operation_name?,
          root_value=self.root_value,
          context~,
        ) {
        RequestError(errs) =>
          [
            @ws.SendText(
              gql_ws_message("error", Some(id), Some(gql_ws_errors_json(errs))),
            ),
          ]
        EventStream(payloads) => {
          let sends : Array[@moonasgi.WsSend] = []
          for p in payloads {
            sends.push(@ws.SendText(gql_ws_message("next", Some(id), Some(p))))
          }
          sends.push(@ws.SendText(gql_ws_message("complete", Some(id), None)))
          sends
        }
      }
    Ok(_) => {
      // A query or mutation over the subscribe transport: a single execution
      // result, then complete.
      let result = @exec.execute(
        self.schema,
        self.resolvers,
        query,
        variables~,
        operation_name?,
        root_value=self.root_value,
        context~,
      )
      [
        @ws.SendText(gql_ws_message("next", Some(id), Some(result))),
        @ws.SendText(gql_ws_message("complete", Some(id), None)),
      ]
    }
  }
}

///|
/// Build an `error` message carrying a single message string.
fn err_message(id : String, message : String) -> String {
  gql_ws_message(
    "error",
    Some(id),
    Some(gql_ws_errors_json([@lang.GqlError::msg(message)])),
  )
}

///|
/// Parse, validate, and select `query`'s operation, returning its type or the
/// request errors that stop it from starting. The peek that routes a `subscribe`
/// to the subscription stream or to `execute` (query/mutation), and turns a
/// parse/validation failure into an `error` message rather than a `next`.
fn operation_type_of(
  schema : @schema.Schema,
  query : String,
  operation_name : String?,
) -> Result[@lang.OperationType, Array[@lang.GqlError]] {
  let doc = @lang.parse(query) catch { e => return Err([@lang.refusal(e)]) }
  let verrors = @valid.validate(schema, doc)
  if verrors.length() > 0 {
    return Err(verrors)
  }
  match @exec.operation_type(schema, doc, operation_name) {
    Ok(kind) => Ok(kind)
    Err(e) => Err([e])
  }
}
