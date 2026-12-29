///|
/// The subscription behind `Subscription.tick`: `times` events, numbered from one.
fn subscribers() -> @exec.Subscribers {
  let subs = @exec.Subscribers::new()
  subs.stream("Subscription", "tick", fn(
    info,
  ) -> @exec.Stream raise @exec.FieldError {
    let times : Int32? = info.read("times")
    let n = times.unwrap_or(3)
    let (stream, sender) = @exec.Stream::channel()
    for i in 1..<=n {
      let m : Map[String, Json] = Map([])
      m["n"] = Json(i)
      sender.send(Json(m)) catch {
        _ => ()
      }
    }
    sender.close()
    stream
  })
  subs
}

///|
/// A header list as the JSON array of pairs a reader can print.
fn header_pairs(headers : Array[(String, String)]) -> Json {
  let out : Array[Json] = []
  for h in headers {
    out.push(Json([Json(h.0), Json(h.1)]))
  }
  Json(out)
}

///|
/// An object literal from ordered entries.
fn obj(entries : Array[(String, Json)]) -> Json {
  let m : Map[String, Json] = Map([])
  for e in entries {
    m[e.0] = e.1
  }
  Json(m)
}

///|
/// One event the application produced, as the line the driver prints.
fn event_line(event : @spec.Event) -> Json? {
  match event {
    @spec.Event::HttpResponseStart(status~, headers~, ..) =>
      Some(
        obj([
          ("op", Json("http_start")),
          ("status", Json(status)),
          ("headers", header_pairs(headers)),
        ]),
      )
    @spec.Event::HttpResponseBody(body~, more_body~) =>
      Some(
        obj([
          ("op", Json("http_body")),
          ("body", Json(@utf8.decode_lossy(body[:]))),
          ("more", Json(more_body)),
        ]),
      )
    @spec.Event::WebSocketAccept(subprotocol~, headers~) =>
      Some(
        obj([
          ("op", Json("ws_accept")),
          ("subprotocol", Json(subprotocol.unwrap_or(""))),
          ("headers", header_pairs(headers)),
        ]),
      )
    @spec.Event::WebSocketSendText(text) =>
      Some(obj([("op", Json("ws_text")), ("text", Json(text))]))
    @spec.Event::WebSocketClose(code~, reason~) =>
      Some(
        obj([
          ("op", Json("ws_close")),
          ("code", Json(code)),
          ("reason", Json(reason)),
        ]),
      )
    _ => None
  }
}

///|
/// Write one line to the conformance script, holding the write lock so that a
/// subscription task and the read loop cannot interleave a half-written line.
async fn emit(out : @stdio.Output, lock : @async.Mutex, line : Json) -> Unit {
  lock.acquire()
  defer lock.release()
  out.write(@moonjson.dumps(line) + "\n")
}

///|
/// The fields every HTTP step carries, defaulted the way a real request would be.
fn http_step(m : Map[String, Json]) -> HttpStep {
  let verb = match m.get("method") {
    Some(String(s)) => s
    _ => "POST"
  }
  let path = match m.get("path") {
    Some(String(s)) => s
    _ => "/graphql"
  }
  let query = match m.get("query") {
    Some(String(s)) => s
    _ => ""
  }
  let headers : Array[(String, String)] = match m.get("headers") {
    Some(Array(items)) => {
      let out : Array[(String, String)] = []
      for item in items {
        match item {
          Array(pair) =>
            if pair.length() == 2 {
              match (pair[0], pair[1]) {
                (String(k), String(v)) => out.push((k, v))
                _ => ()
              }
            }
          _ => ()
        }
      }
      out
    }
    _ => []
  }
  let body = match m.get("body") {
    Some(String(s)) => s
    _ => ""
  }
  { verb, path, query, headers, body, }
}

///|
/// One HTTP step's request line and body.
priv struct HttpStep {
  verb : String
  path : String
  query : String
  headers : Array[(String, String)]
  body : String
}

///|
/// Answer one HTTP step: run the application with the scope and the one request
/// event a server would send, and print the events it produced.
async fn do_http(
  app : @moonasgi.AsgiApp,
  out : @stdio.Output,
  lock : @async.Mutex,
  step : Map[String, Json],
) -> Unit {
  let req = http_step(step)
  let scope = @spec.Scope::Http(
    @spec.HttpScope::new(
      http_method=req.verb,
      path=req.path,
      query_string=@utf8.encode(req.query),
      headers=req.headers,
    ),
  )
  let lines : Array[Json] = []
  let receive : @moonasgi.Receive = () => {
    @spec.Event::HttpRequest(body=@utf8.encode(req.body), more_body=false)
  }
  let send : @moonasgi.Send = e => {
    match event_line(e) {
      Some(line) => lines.push(line)
      None => ()
    }
  }
  app(scope, receive, send)
  for line in lines {
    emit(out, lock, line)
  }
  emit(out, lock, obj([("op", Json("end"))]))
}

///|
/// An open WebSocket: the queue its inbound events are read from, and the task
/// running the application, which is cancelled when the script closes it.
priv struct Session {
  inbox : @aqueue.Queue[@spec.Event]
  task : @async.Task[Unit]
}

///|
/// Drive the conformance script: one line in, the events it caused out.
async fn main {
  let input = @stdio.stdin
  let out = @stdio.stdout
  let lock = @async.Mutex::Mutex()
  let schema = shop()
  let res = resolvers()
  let subs = subscribers()
  let http_app = @server.graphql_app(schema, res)
  let ws_app = @server.graphql_ws_app(schema, res, subs)
  @async.with_task_group(async fn(group) {
    let mut session : Session? = None
    let mut running = true
    while running {
      let line = input.read_until("\n") catch { _ => None }
      let text = match line {
        None => break
        Some(t) => t
      }
      if text.trim() == "" {
        continue
      }
      let parsed = @moonjson.loads(text, flavor=@moonjson.strict) catch {
        _ => continue
      }
      let m = match parsed {
        Object(m) => m
        _ => continue
      }
      let op = match m.get("op") {
        Some(String(s)) => s
        _ => ""
      }
      match op {
        "http" => do_http(http_app, out, lock, m)
        "ws_open" => {
          let inbox : @aqueue.Queue[@spec.Event] = @aqueue.Queue::Queue(
            kind=@aqueue.Unbounded,
          )
          inbox.put(@spec.Event::WebSocketConnect)
          let path = match m.get("path") {
            Some(String(s)) => s
            _ => "/graphql"
          }
          let subprotocols : Array[String] = match m.get("subprotocols") {
            Some(Array(items)) => {
              let list : Array[String] = []
              for item in items {
                match item {
                  String(s) => list.push(s)
                  _ => ()
                }
              }
              list
            }
            _ => []
          }
          let scope = @spec.Scope::WebSocket(
            @spec.WebSocketScope::new(path~, subprotocols~),
          )
          let receive : @moonasgi.Receive = () => inbox.get()
          let send : @moonasgi.Send = e => {
            match event_line(e) {
              Some(l) => emit_line(out, lock, l)
              None => ()
            }
          }
          let task = group.spawn(async fn() { ws_app(scope, receive, send) })
          session = Some({ inbox, task, })
          emit(out, lock, obj([("op", Json("end"))]))
        }
        "ws_send" => {
          let text = match m.get("text") {
            Some(String(s)) => s
            _ => ""
          }
          match session {
            Some(s) =>
              s.inbox.put(
                @spec.Event::WebSocketReceive(text=Some(text), bytes=None),
              )
            None => ()
          }
          emit(out, lock, obj([("op", Json("end"))]))
        }
        "ws_close" => {
          match session {
            Some(s) => {
              s.task.cancel()
              s.inbox.put(
                @spec.Event::WebSocketDisconnect(code=1000, reason=Some("bye")),
              )
              session = None
            }
            None => ()
          }
          emit(out, lock, obj([("op", Json("end"))]))
        }
        "quit" => running = false
        _ => emit(out, lock, obj([("op", Json("unknown"))]))
      }
    }
    // A connection the script left open ends with the script.
    match session {
      Some(s) => s.task.cancel()
      None => ()
    }
  })
}

///|
/// `emit` for a call site that cannot await: the send callback of an application
/// is asynchronous, so this is the asynchronous one under a shorter name.
async fn emit_line(
  out : @stdio.Output,
  lock : @async.Mutex,
  line : Json,
) -> Unit {
  emit(out, lock, line)
}
