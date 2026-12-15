///|
/// Automatic Persisted Queries (APQ v1) and parsed-document caching via `@server.QueryCache`.
///
///     moon run src/examples/35-apq-cache --target native
#coverage.skip
fn main {
  let schema = @moongql.Schema::new()
  let query = schema.object("Query")
  query.field("hello", NonNull(Scalar("String")))
  let resolvers = @moongql.Resolvers::new()
  resolvers.field("Query", "hello", _info => Json("world"))

  let cache = @server.QueryCache::new(apq_cap=32L, parse_cap=32L, verify_hash=fn(
    hash,
    q,
  ) {
    hash == "sha:" + q
  })
  let client = @moonasgi.TestClient::new(
    @server.graphql_handler(schema, resolvers, ide=@server.off, cache~),
  )
  let q = "{ hello }"
  let sha = "sha:" + q
  let headers = [("content-type", "application/json")]

  let miss = client.post(
    "/graphql",
    body=@utf8.encode(
      @moonjson.dumps({
        "extensions": { "persistedQuery": { "version": 1, "sha256Hash": sha } },
      }),
    ),
    headers~,
  )
  println("miss: \{miss.text()}")

  let reg = client.post(
    "/graphql",
    body=@utf8.encode(
      @moonjson.dumps({
        "query": q,
        "extensions": { "persistedQuery": { "version": 1, "sha256Hash": sha } },
      }),
    ),
    headers~,
  )
  println("register: \{reg.text()}")

  let hit = client.post(
    "/graphql",
    body=@utf8.encode(
      @moonjson.dumps({
        "extensions": { "persistedQuery": { "version": 1, "sha256Hash": sha } },
      }),
    ),
    headers~,
  )
  println("hit: \{hit.text()}")
  println(
    "apq_hits=\{cache.apq_stats().hit_count}, parse_hits=\{cache.parse_stats().hit_count}",
  )
}
