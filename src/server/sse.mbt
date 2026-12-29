///|
/// GraphQL-over-SSE framing helpers supporting both Distinct Connections mode
/// and Single Connection mode.
#derive(Eq)
pub(all) enum SseMode {
  Distinct
  Single
}

///|
/// Format a GraphQL JSON response payload as an SSE `next` event frame.
pub fn sse_next_frame(payload : Json) -> String {
  "event: next\ndata: " + @moonjson.dumps(payload) + "\n\n"
}

///|
/// Format an SSE `complete` event frame terminating a GraphQL event stream.
pub fn sse_complete_frame() -> String {
  "event: complete\ndata: {}\n\n"
}

///|
/// Format a sequence of GraphQL incremental or subscription payloads into an
/// SSE event stream body.
pub fn sse_stream_body(payloads : Array[Json]) -> String {
  let buf = StringBuilder()
  for p in payloads {
    buf.write_string(sse_next_frame(p))
  }
  buf.write_string(sse_complete_frame())
  buf.to_string()
}

///|
/// Whether an HTTP `Accept` header requests `text/event-stream`.
pub fn wants_sse(accept : String) -> Bool {
  accept.to_lower().contains("text/event-stream")
}

///|
/// Build an `@moonasgi.Response` carrying a GraphQL-over-SSE stream body.
pub fn sse_response(payloads : Array[Json]) -> @moonasgi.Response {
  @moonasgi.Response::new(
    200,
    [
      ("content-type", "text/event-stream; charset=utf-8"),
      ("cache-control", "no-cache"),
    ],
    @utf8.encode(sse_stream_body(payloads)),
  )
}
