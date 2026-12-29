///|
/// Open contract for persisted GraphQL document stores (APQ caches, Redis, SQL,
/// or build-time trusted document allowlists).
pub(open) trait PersistedStore {
  fn get(Self, String) -> String?
  fn put(Self, String, String) -> Unit
}

///|
/// In-memory trusted document allowlist store.
/// When `allow_arbitrary_queries` is `false`, any raw query string not present
/// in this store is rejected before parsing or execution.
pub struct TrustedStore {
  docs : Map[String, String]
  allow_arbitrary_queries : Bool
}

///|
/// Create a new `TrustedStore`.
pub fn TrustedStore::new(
  allow_arbitrary_queries~ : Bool = false,
) -> TrustedStore {
  { docs: Map([]), allow_arbitrary_queries, }
}

///|
/// Register a trusted document by its ID or SHA-256 hash.
pub fn TrustedStore::register(
  self : TrustedStore,
  id : String,
  query : String,
) -> Unit {
  self.docs[id] = query
}

///|
/// Load a trusted document allowlist from a JSON object mapping `doc_id -> query`.
pub fn TrustedStore::from_json(
  json : Json,
  allow_arbitrary_queries~ : Bool = false,
) -> TrustedStore {
  let store = TrustedStore::new(allow_arbitrary_queries~)
  match json {
    Object(map) =>
      for id, val in map {
        match val {
          String(q) => store.register(id, q)
          _ => ()
        }
      }
    _ => ()
  }
  store
}

///|
pub impl PersistedStore for TrustedStore with fn get(self, id) {
  self.docs.get(id)
}

///|
pub impl PersistedStore for TrustedStore with fn put(self, id, query) {
  if self.allow_arbitrary_queries {
    self.docs[id] = query
  }
}

///|
/// Resolve a GraphQL request against a `TrustedStore`.
/// Returns `Ok(query_text)` when allowed, or `Err(reason)` when rejected.
pub fn resolve_trusted(
  store : TrustedStore,
  document_id? : String,
  query? : String,
) -> Result[String, String] {
  if document_id is Some(id) {
    match store.docs.get(id) {
      Some(doc) => return Ok(doc)
      None => return Err("trusted document not found: \{id}")
    }
  }
  match query {
    Some(q) =>
      if store.allow_arbitrary_queries {
        Ok(q)
      } else {
        Err("arbitrary GraphQL queries are disabled")
      }
    None => Err("missing documentId or query")
  }
}
