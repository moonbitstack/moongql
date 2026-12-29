// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// The application a server mounts: one request in, one response out, with the
/// async engine behind it so resolvers that wait work, and with incremental
/// delivery when the client asks for it.
///
/// `graphql_handler` stays the synchronous request-to-response function — it is
/// what moonasgi's `TestClient` drives and what a program embedding moongql
/// calls directly. This application reads the request's events itself, so it can
/// start the response before the last payload is computed.

///|
/// The media type of an incremental response: one multipart document, the boundary
/// the parts are separated by, and the version of the format, so a client knows
/// how to read the parts.
pub fn incremental_content_type(boundary : String) -> String {
  "multipart/mixed; boundary=\"" + boundary + "\"; deferSpec=20220824"
}

///|
/// Whether a client's `Accept` asks for the incremental response. A client that
/// does not is answered with one plain JSON body, which is what every
/// pre-incremental client expects.
fn wants_incremental(accept : String?) -> Bool {
  match accept {
    None => false
    Some(h) => h.contains("multipart/mixed") || h.contains("deferSpec")
  }
}

///|
/// One payload as a multipart part: a boundary line, the part's headers, and the
/// payload itself. Parts end with the closing boundary rather than each carrying
/// it, so `close_multipart` writes the last one.
pub fn multipart_part(boundary : String, payload : Json) -> String {
  let body = @moonjson.dumps(payload)
  "\r\n--" +
  boundary +
  "\r\nContent-Type: application/json; charset=utf-8\r\n\r\n" +
  body +
  "\r\n"
}

///|
/// The closing boundary of a multipart document.
pub fn multipart_close(boundary : String) -> String {
  "\r\n--" + boundary + "--\r\n"
}

///|
/// How an incremental response is written: the boundary its parts use. A client
/// that sends `Accept: multipart/mixed; boundary=...` picks its own; otherwise the
/// server's is used, which is what the specification allows.
fn boundary_of(accept : String?) -> String {
  let header = match accept {
    None => return "-"
    Some(h) => h
  }
  let at = match header.find("boundary=") {
    None => return "-"
    Some(i) => i
  }
  let rest = header[at + 9:].to_owned()
  let stop = match rest.find(";") {
    Some(i) => i
    None => rest.length()
  }
  let raw = rest[:stop].trim().to_owned()
  // A boundary may be quoted; the quotes are not part of it.
  let candidate = if raw.length() >= 2 &&
    raw[0] == '"' &&
    raw[raw.length() - 1] == '"' {
    raw[1:raw.length() - 1].to_owned()
  } else {
    raw
  }
  if candidate == "" {
    "-"
  } else {
    candidate
  }
}

///|
/// Lift the GraphQL handler onto the load-bearing `AsgiApp` a server binds to.
///
/// A `POST` on `path` runs the request with the asynchronous engine: one JSON
/// response, or — when the client's `Accept` asks for `multipart/mixed` — the
/// initial payload followed by one part per deferred fragment or streamed list
/// item. A `GET` serves the IDE, or runs a query operation with `?query=`.
///
/// Mount it in mooncat (or any ASGI server) where the schema should be reachable;
/// `graphql_handler` is the same endpoint as a plain request-to-response function.
pub fn graphql_app(
  schema : @schema.Schema,
  resolvers : @exec.Resolvers,
  path~ : String = "/graphql",
  ide~ : Ide = site,
  limits~ : @exec.Limits = @exec.limits,
  cache? : QueryCache,
) -> @moonasgi.AsgiApp {
  async fn(scope, receive, send) {
    let http = match scope {
      @spec.Http(h) => h
      _ => {
        let body = @utf8.encode("Not Found")
        send(
          @spec.Event::HttpResponseStart(
            status=404,
            headers=[("content-type", "text/plain; charset=utf-8")],
            trailers=false,
          ),
        )
        send(@spec.Event::HttpResponseBody(body~, more_body=false))
        return
      }
    }
    if http.path != path {
      return reply(send, 404, "Not Found")
    }
    let accept = header_of(http.headers, "accept")
    let wire = match wire_of(accept) {
      Some(w) => w
      None =>
        return reply(
          send, 406, "Not Acceptable: this endpoint serves application/graphql-response+json or application/json",
        )
    }
    match http.http_method {
      "GET" | "HEAD" => {
        let params = query_params(http.query_string)
        let resolved : String? = match cache {
          None => params.get("query")
          Some(c) => {
            let exts = match parse_extensions_param(params) {
              Ok(m) => m
              Err(msg) => return reply(send, 400, msg)
            }
            match c.resolve_apq(params.get("query"), exts) {
              Ok(q) => q
              Err(err) =>
                return send_json(send, wire, @exec.build_response(None, [err]))
            }
          }
        }
        match resolved {
          Some(q) =>
            run_get(schema, resolvers, wire, params, q, send, limits, cache?)
          None =>
            if ide.is_off() {
              reply(send, 405, "Method Not Allowed")
            } else {
              let page = @utf8.encode(ide.html(endpoint=path, schema~))
              send(
                @spec.Event::HttpResponseStart(
                  status=200,
                  headers=[("content-type", "text/html; charset=utf-8")],
                  trailers=false,
                ),
              )
              send(@spec.Event::HttpResponseBody(body=page, more_body=false))
            }
        }
      }
      "POST" =>
        match header_of(http.headers, "content-type") {
          None =>
            reply(send, 415, "POST requires a Content-Type of application/json")
          Some(ct) =>
            if !ci_eq(media_type(ct), "application/json") {
              reply(
                send,
                415,
                "Unsupported Content-Type '" + media_type(ct) + "'",
              )
            } else {
              read_body(
                receive,
                send,
                schema,
                resolvers,
                wire,
                accept,
                limits,
                cache?,
              )
            }
        }
      _ => reply(send, 405, "Method Not Allowed")
    }
  }
}
