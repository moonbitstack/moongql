///|
test "query_params decodes + spaces, percent-escapes, UTF-8, and = via moonurl.unescape" {
  let qs = @utf8.encode(
    "query=query+Q%7Buser%7D&variables=%7B%22k%22%3A%22a%3Db+%E4%B8%AD%E6%96%87%22%7D",
  )
  let params = query_params(qs)
  assert_eq(params.get("query"), Some("query Q{user}"))
  assert_eq(params.get("variables"), Some("{\"k\":\"a=b 中文\"}"))
}

///|
test "graphql_handler supports APQ lifecycle, verify_hash, and parsed document cache" {
  let (schema, resolvers) = server_schema()
  let cache = QueryCache::new(apq_cap=16L, parse_cap=16L, verify_hash=fn(h, q) {
    h == "sha:" + q
  })
  let client = @moonasgi.TestClient::new(
    graphql_handler(schema, resolvers, ide=off, cache~),
  )
  let q_text = "{ user(id: \"1\") { id name } }"
  let sha = "sha:" + q_text

  // 1. Hash-only miss -> PersistedQueryNotFound
  let miss_body = @utf8.encode(
    @moonjson.dumps({
      "extensions": { "persistedQuery": { "version": 1, "sha256Hash": sha } },
    }),
  )
  let r1 = client.post("/graphql", body=miss_body, headers=json_headers())
  assert_eq(r1.status, 200)
  assert_true(r1.text().contains("PERSISTED_QUERY_NOT_FOUND"))

  // 2. Mismatched hash rejected
  let bad_body = @utf8.encode(
    @moonjson.dumps({
      "query": q_text,
      "extensions": {
        "persistedQuery": { "version": 1, "sha256Hash": "wrong" },
      },
    }),
  )
  let r_bad = client.post("/graphql", body=bad_body, headers=json_headers())
  assert_true(r_bad.text().contains("PERSISTED_QUERY_MISMATCH"))

  // 3. Register query + hash
  let reg_body = @utf8.encode(
    @moonjson.dumps({
      "query": q_text,
      "extensions": { "persistedQuery": { "version": 1, "sha256Hash": sha } },
    }),
  )
  let r2 = client.post("/graphql", body=reg_body, headers=json_headers())
  assert_eq(r2.status, 200)
  assert_true(r2.text().contains("Alice"))

  // 4. Subsequent hash-only POST hits APQ + parse cache
  let r3 = client.post("/graphql", body=miss_body, headers=json_headers())
  assert_eq(r3.status, 200)
  assert_true(r3.text().contains("Alice"))

  // 5. Hash-only GET hits APQ via moonurl-decoded extensions
  let get_ext = @moonurl.escape_text(
    @moonjson.dumps({ "persistedQuery": { "version": 1, "sha256Hash": sha } })[:],
    kind=Query,
  )
  let r4 = client.get("/graphql?extensions=" + get_ext)
  assert_eq(r4.status, 200)
  assert_true(r4.text().contains("Alice"))
  assert_true(cache.apq_stats().hit_count >= 2L)
  assert_true(cache.parse_stats().hit_count >= 2L)

  cache.invalidate_all()
  let r5 = client.post("/graphql", body=miss_body, headers=json_headers())
  assert_true(r5.text().contains("PERSISTED_QUERY_NOT_FOUND"))
}

///|
async test "graphql_app supports APQ and parse_cached over ASGI" {
  let (schema, resolvers) = demo()
  let cache = QueryCache::new()
  let app = graphql_app(schema, resolvers, ide=off, cache~)
  let q_text = "{ hello }"
  let sha = "hash-async-1"

  let reg_body = @utf8.encode(
    @moonjson.dumps({
      "query": q_text,
      "extensions": { "persistedQuery": { "version": 1, "sha256Hash": sha } },
    }),
  )
  let ev1 = call_app(
    app,
    http_scope("POST", "/graphql", [("content-type", "application/json")]),
    Some(reg_body),
  )
  assert_true(body_of(ev1).contains("world"))

  let hit_body = @utf8.encode(
    @moonjson.dumps({
      "extensions": { "persistedQuery": { "version": 1, "sha256Hash": sha } },
    }),
  )
  let ev2 = call_app(
    app,
    http_scope("POST", "/graphql", [("content-type", "application/json")]),
    Some(hit_body),
  )
  assert_true(body_of(ev2).contains("world"))
  assert_true(cache.apq_stats().hit_count >= 1L)
  assert_true(cache.parse_stats().hit_count >= 1L)
}
