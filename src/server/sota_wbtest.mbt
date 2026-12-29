///|
test "TrustedStore enforces allowlist and supports lookup" {
  let store = TrustedStore::new(allow_arbitrary_queries=false)
  store.register("q1", "{ ping }")
  assert_eq(resolve_trusted(store, document_id="q1"), Ok("{ ping }"))
  assert_true(resolve_trusted(store, query="{ secret }") is Err(_))
  assert_true(resolve_trusted(store, document_id="missing") is Err(_))
}

///|
test "GraphQL-over-SSE framing emits next and complete events" {
  let body = sse_stream_body([Json(Map([("data", Json(1))]))])
  assert_true(body.contains("event: next\n"))
  assert_true(body.contains("event: complete\n"))
  assert_true(wants_sse("text/event-stream, application/json"))
  assert_false(wants_sse("application/json"))
}

///|
test "GraphQL multipart upload enforces byte limits" {
  let files : Map[String, Upload] = Map([
    (
      "0",
      {
        filename: "a.txt",
        mime_type: "text/plain",
        content: @utf8.encode("hello"),
      },
    ),
  ])
  let ok = parse_upload_request(
    "{\"query\":\"mutation($f:Upload!){u(f:$f)}\"}",
    "{\"0\":[\"variables.f\"]}",
    files,
    max_file_bytes=10,
  )
  assert_eq(ok.files.length(), 1)
  let refused : Result[MultipartRequest, UploadError] = Ok(
    parse_upload_request(
      "{\"query\":\"mutation($f:Upload!){u(f:$f)}\"}",
      "{\"0\":[\"variables.f\"]}",
      files,
      max_file_bytes=2,
    ),
  ) catch {
    e => Err(e)
  }
  assert_true(refused is Err(LimitExceeded(_)))
}
