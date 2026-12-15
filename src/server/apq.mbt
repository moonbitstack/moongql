///|
/// Automatic Persisted Queries (APQ) and parsed-document cache backed by
/// `@moonkart/concurrent.AsyncCache`.
pub struct QueryCache {
  persisted : @concurrent.AsyncCache[String, String]
  parsed : @concurrent.AsyncCache[String, @lang.Document]
  verify_hash : ((String, String) -> Bool)?
}

///|
/// Create a `QueryCache` with LRU capacities (`apq_cap`, `parse_cap`), optional
/// `ttl_ms`, custom `clock`, and optional `verify_hash(sha256_hex, query)` hook.
pub fn QueryCache::new(
  apq_cap~ : Int64 = 512L,
  parse_cap~ : Int64 = 512L,
  ttl_ms~ : Int64 = 0L,
  clock? : () -> Int64,
  verify_hash? : (String, String) -> Bool,
) -> QueryCache {
  let apq_base = if ttl_ms > 0L {
    @moonkart.lru_cache(cap=apq_cap, clock?, expiry=@moonkart.ttl(ttl_ms))
  } else {
    @moonkart.lru_cache(cap=apq_cap, clock?)
  }
  let parse_base = if ttl_ms > 0L {
    @moonkart.lru_cache(cap=parse_cap, clock?, expiry=@moonkart.ttl(ttl_ms))
  } else {
    @moonkart.lru_cache(cap=parse_cap, clock?)
  }
  {
    persisted: @concurrent.AsyncCache::new(apq_base),
    parsed: @concurrent.AsyncCache::new(parse_base),
    verify_hash,
  }
}

///|
fn apq_error(message : String, code : String) -> @lang.GqlError {
  { message, path: [], locations: [], extensions: Map([("code", Json(code))]), }
}

///|
/// Resolve `query` against `extensions["persistedQuery"]` (APQ v1).
pub fn QueryCache::resolve_apq(
  self : QueryCache,
  query : String?,
  extensions : Map[String, Json],
) -> Result[String?, @lang.GqlError] {
  let pq = match extensions.get("persistedQuery") {
    None | Some(Null) => return Ok(query)
    Some(Object(m)) => m
    Some(_) =>
      return Err(
        apq_error("PersistedQueryNotSupported", "PERSISTED_QUERY_NOT_SUPPORTED"),
      )
  }
  match pq.get("version") {
    Some(Number(v, ..)) if v == 1.0 => ()
    _ =>
      return Err(
        apq_error("PersistedQueryNotSupported", "PERSISTED_QUERY_NOT_SUPPORTED"),
      )
  }
  let hash = match pq.get("sha256Hash") {
    Some(String(h)) if h != "" => h
    _ =>
      return Err(
        apq_error("PersistedQueryNotSupported", "PERSISTED_QUERY_NOT_SUPPORTED"),
      )
  }
  match query {
    None =>
      match self.persisted.get(hash) {
        Some(q) => Ok(Some(q))
        None =>
          Err(apq_error("PersistedQueryNotFound", "PERSISTED_QUERY_NOT_FOUND"))
      }
    Some(q) => {
      match self.verify_hash {
        Some(check) =>
          if !check(hash, q) {
            return Err(
              apq_error(
                "provided sha does not match query", "PERSISTED_QUERY_MISMATCH",
              ),
            )
          }
        None => ()
      }
      self.persisted.set(hash, q)
      Ok(Some(q))
    }
  }
}

///|
/// Parse and cache `query` synchronously (for `graphql_handler`).
pub fn QueryCache::parse_sync(
  self : QueryCache,
  query : String,
) -> @lang.Document raise {
  self.parsed.inner().get_with(query, q => @lang.parse(q))
}

///|
/// Parse and cache `query` asynchronously with per-key coalescing (for `graphql_app`).
pub async fn QueryCache::parse_cached(
  self : QueryCache,
  query : String,
) -> @lang.Document {
  self.parsed.get_with(query, q => @lang.parse(q))
}

///|
/// Return hit/miss/eviction counters for persisted queries.
pub fn QueryCache::apq_stats(self : QueryCache) -> @moonkart.CacheStats {
  self.persisted.stats()
}

///|
/// Return hit/miss/eviction counters for parsed GraphQL documents.
pub fn QueryCache::parse_stats(self : QueryCache) -> @moonkart.CacheStats {
  self.parsed.stats()
}

///|
/// Clear all cached persisted queries and parsed documents.
pub fn QueryCache::invalidate_all(self : QueryCache) -> Unit {
  self.persisted.invalidate_all()
  self.parsed.invalidate_all()
}
