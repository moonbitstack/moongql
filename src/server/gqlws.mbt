///|
/// The `graphql-transport-ws` subprotocol (the wire protocol GraphiQL and the
/// `graphql-ws` client library speak, and what strawberry serves) over the
/// moonasgi WebSocket seam. A `WebSocketHandler` whose `on_receive` folds each
/// inbound control message into the frames a server sends back:
///
/// - `connection_init` -> `connection_ack` (a second init closes with 4429); its
///   `payload` becomes the connection parameters every operation sees on its
///   context
/// - `ping` -> `pong` (echoing any payload)
/// - `subscribe` -> a run of `next` messages, one per event, then `complete`;
///   a request that fails to start (parse/validation/no-source) yields a single
///   `error` message instead, per the spec's distinction between a request error
///   and an execution result
/// - `complete` (client) -> the operation id is released for reuse
///
/// A `subscribe` before `connection_init` closes with 4401, and a `subscribe`
/// naming an id that is currently running closes with 4409; an id whose operation
/// has finished is free again, which is what the protocol means by unique "among
/// all *active* subscribers". A binary frame or an unparseable message closes with
/// 4400.
///
/// The source is the synchronous pull stream from `create_source_event_stream`,
/// so a subscription's events are delivered as an ordered `next` run followed by
/// `complete` — the protocol exactly as a client observes it, testable on every
/// backend through the moonasgi `TestClient` without an async runtime. A live
/// async source (an infinite stream that blocks between events) is the async
/// native variant that lifts this same message handling onto a real socket.

///|
/// One `graphql-transport-ws` connection: the schema it serves plus the protocol
/// state a connection carries — whether `connection_init` has arrived, the
/// parameters it brought, the operation ids currently running, and the two timers
/// the protocol defines.
///
/// This package has no async runtime and no clock of its own, so the timers are
/// state plus a transition and nothing more: a server drives them by calling
/// `tick` with a millisecond reading of a monotonic clock, as often as it likes
/// (once a second is plenty), and sending whatever frames come back. Nothing else
/// starts the connection-init countdown or emits a keep-alive `ping`.
pub struct GqlWs {
  schema : @schema.Schema
  resolvers : @exec.Resolvers
  subscribers : @exec.Subscribers
  root_value : Json
  context : Json
  init_timeout : Int64
  ping_interval : Int64
  mut initialized : Bool
  mut params : Json
  mut opened : Int64?
  mut pinged : Int64
  active : Map[String, Unit]
}

///|
/// Open a connection's protocol state for `schema` / `resolvers` / `subscribers`.
/// `root_value` and `context` are threaded to every operation the way `execute`
/// threads them.
///
/// `init_timeout` is how long a client may take to send `connection_init` before
/// `tick` closes the socket with 4408, and `ping_interval` how long the server
/// waits between keep-alive `ping` frames; both are milliseconds, and either is
/// switched off by passing zero.
pub fn GqlWs::new(
  schema : @schema.Schema,
  resolvers : @exec.Resolvers,
  subscribers : @exec.Subscribers,
  root_value~ : Json = Json::null(),
  context~ : Json = Json::null(),
  init_timeout~ : Int64 = 3000,
  ping_interval~ : Int64 = 12000,
) -> GqlWs {
  {
    schema,
    resolvers,
    subscribers,
    root_value,
    context,
    init_timeout,
    ping_interval,
    initialized: false,
    params: Json::null(),
    opened: None,
    pinged: 0,
    active: Map([]),
  }
}

///|
/// Handle one inbound message, returning the frames to send back.
pub fn GqlWs::recv(
  self : GqlWs,
  msg : @moonasgi.WsMessage,
) -> Array[@moonasgi.WsSend] {
  match msg {
    @ws.Text(t) => self.recv_text(t)
    @ws.Binary(_) =>
      [@ws.Close(code=4400, reason="binary frames are not allowed")]
  }
}

///|
/// Drive the connection's timers from a monotonic clock reading in milliseconds,
/// returning the frames the elapsed time calls for: the 4408 close when
/// `connection_init` did not arrive in time, or a keep-alive `ping`.
///
/// The first call starts the clock, so a server should tick as soon as it has
/// accepted the socket and keep ticking for as long as it holds it.
pub fn GqlWs::tick(self : GqlWs, now : Int64) -> Array[@moonasgi.WsSend] {
  let since = match self.opened {
    None => {
      self.opened = Some(now)
      self.pinged = now
      return []
    }
    Some(t0) => now - t0
  }
  if !self.initialized {
    if self.init_timeout > 0 && since >= self.init_timeout {
      return [@ws.Close(code=4408, reason="Connection initialisation timeout")]
    }
    return []
  }
  if self.ping_interval > 0 && now - self.pinged >= self.ping_interval {
    self.pinged = now
    return [@ws.SendText(gql_ws_message("ping", None, None))]
  }
  []
}

///|
/// Claim operation `id` for an operation that is starting, answering `false` when
/// the id is already running — the caller must then close the socket with 4409.
///
/// `recv` claims and releases an id itself, because a pull source is drained
/// before it returns. A server streaming a live source claims the id when it
/// starts the task and calls `release` when the task sends its last frame; that is
/// what keeps 4409 meaning "still running" rather than "used once".
pub fn GqlWs::claim(self : GqlWs, id : String) -> Bool {
  if self.active.get(id) is Some(_) {
    return false
  }
  self.active[id] = ()
  true
}
