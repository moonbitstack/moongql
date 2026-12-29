///|
/// The HTTP surface: an in-browser IDE page plus the GraphQL endpoint, wired as a
/// `moonasgi` handler so moongql plugs straight into `mooncat` (or any server that
/// binds the ASGI seam). It follows the GraphQL-over-HTTP specification: a `POST`
/// carries an `application/json` request body, a `GET` carries the same fields in
/// its query string (query operations only) or serves the IDE, and the response
/// media type is negotiated from `Accept`. Everything rides the synchronous
/// `run_http_app` core moonasgi exposes, so the whole thing is testable on every
/// backend through `TestClient` without an async runtime.

///|
/// The GraphiQL IDE page, wired to fetch against `endpoint`. This is what
/// `site` (the default `Ide`) serves; the pages are built in `ide.mbt`.
pub fn graphiql_html(endpoint~ : String = "/graphql") -> String {
  graphiql.html(endpoint~)
}

///|
/// An `application/json` error reply carrying a single `errors` entry, for the
/// transport-level failures (wrong path, wrong method, an unacceptable or missing
/// media type, an unreadable body) that stop a request before the executor runs.
fn error_response(status : Int32, message : String) -> @moonasgi.Response {
  let errs : Array[Json] = [Json(Map([("message", Json(message))]))]
  @moonasgi.Response::json(status~, Json(Map([("errors", Json(errs))])))
}

///|
/// The media type a GraphQL response is written as. `GraphqlJson` is the
/// GraphQL-over-HTTP media type, under which the status code carries meaning: a
/// request error answers 400, an operation that ran answers 200 whatever its field
/// errors say. `AppJson` is the legacy `application/json` older clients speak,
/// where every GraphQL response is a 200.
priv enum Wire {
  AppJson
  GraphqlJson
}

///|
/// An ASCII upper-case code point folded to lower case.
fn fold_case(c : Int32) -> Int32 {
  if c >= 65 && c <= 90 {
    c + 32
  } else {
    c
  }
}

///|
/// ASCII-case-insensitive equality, for the header names and media types HTTP
/// does not fix a case for.
fn ci_eq(a : String, b : String) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i in 0..<a.length() {
    if fold_case(a[i].to_int()) != fold_case(b[i].to_int()) {
      return false
    }
  }
  true
}

///|
/// Split `s` on every occurrence of `sep`, keeping empty pieces.
fn split_on(s : String, sep : Char) -> Array[String] {
  let out : Array[String] = []
  let cur = StringBuilder()
  for c in s {
    if c == sep {
      out.push(cur.to_string())
      cur.reset()
    } else {
      cur.write_char(c)
    }
  }
  out.push(cur.to_string())
  out
}

///|
/// Strip leading and trailing spaces and tabs.
fn trim_ws(s : String) -> String {
  let mut a = 0
  let mut b = s.length()
  while a < b && (s[a].to_int() == 32 || s[a].to_int() == 9) {
    a = a + 1
  }
  while b > a && (s[b - 1].to_int() == 32 || s[b - 1].to_int() == 9) {
    b = b - 1
  }
  s[a:b].to_owned()
}

///|
/// A media type with its parameters dropped: `application/json; charset=utf-8`
/// is `application/json`.
fn media_type(s : String) -> String {
  trim_ws(split_on(s, ';')[0])
}

///|
/// Read a request header by name, ignoring case.
fn req_header(req : @moonasgi.Request, name : String) -> String? {
  for pair in req.headers {
    if ci_eq(pair.0, name) {
      return Some(pair.1)
    }
  }
  None
}

///|
/// Choose the response media type from an `Accept` header, or `None` when the
/// client accepts neither GraphQL media type and the request is a 406. A client
/// that sends no `Accept` gets `application/json`, which is what every
/// pre-specification client expects.
fn wire_of(accept : String?) -> Wire? {
  let header = match accept {
    None => return Some(AppJson)
    Some(h) => h
  }
  let mut json = false
  for entry in split_on(header, ',') {
    let m = media_type(entry)
    if ci_eq(m, "application/graphql-response+json") {
      return Some(GraphqlJson)
    }
    if ci_eq(m, "application/json") || m == "*/*" || m == "application/*" {
      json = true
    }
    // A client that accepts the incremental format accepts a result, so the
    // negotiation succeeds; whether it gets parts is decided once the document
    // is known to defer something.
    if ci_eq(m, "multipart/mixed") {
      json = true
    }
  }
  if json {
    Some(AppJson)
  } else {
    None
  }
}

///|
/// The `content-type` a response under `wire` carries.
fn wire_content_type(wire : Wire) -> String {
  match wire {
    AppJson => "application/json"
    GraphqlJson => "application/graphql-response+json; charset=utf-8"
  }
}

///|
/// The status a GraphQL response gets. Under `application/json` every response is
/// a 200 and the client reads `errors`; under the GraphQL media type a response
/// with no `data` entry is a request error — the operation never ran — which the
/// specification maps to 400. A batch is neither, and answers 200.
fn wire_status(wire : Wire, body : Json) -> Int32 {
  match wire {
    AppJson => 200
    GraphqlJson =>
      match body {
        Object(m) => if m.get("data") is Some(_) { 200 } else { 400 }
        _ => 200
      }
  }
}
