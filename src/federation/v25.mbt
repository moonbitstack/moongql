///|
/// Apollo Federation v2.3–v2.5 directive definitions and async entity resolver support.
pub let v25_directives : Array[String] = [
  "composeDirective", "interfaceObject", "authenticated", "requiresScopes", "policy",
]

///|
/// Whether `name` is a Federation v2.3–v2.5 authorization/composition directive.
pub fn is_v25_directive(name : String) -> Bool {
  v25_directives.contains(name)
}

///|
/// Render Federation v2.5 `@link` import list covering v2.0–v2.5 directives.
pub fn v25_link_imports() -> Array[String] {
  [
    "@key", "@shareable", "@inaccessible", "@external", "@override", "@requires",
    "@provides", "@tag", "@composeDirective", "@interfaceObject", "@authenticated",
    "@requiresScopes", "@policy",
  ]
}

///|
/// Async entity resolver registry entry for `_entities` batch hydration.
pub(all) struct AsyncEntity {
  name : String
  key : String
  resolve : async (Array[Json], Json) -> Array[Json]
}

///|
/// Resolve a batch of Federation `_entities` representations asynchronously.
pub async fn resolve_entities_async(
  registry : Map[String, AsyncEntity],
  representations : Array[Json],
  context : Json,
) -> Array[Json] {
  let grouped : Map[String, Array[(Int32, Json)]] = Map([])
  for i, rep in representations {
    let ty = match rep {
      Object(m) =>
        match m.get("__typename") {
          Some(String(s)) => s
          _ => ""
        }
      _ => ""
    }
    match grouped.get(ty) {
      Some(list) => list.push((i, rep))
      None => grouped[ty] = [(i, rep)]
    }
  }
  let out : Array[Json] = Array::make(representations.length(), Json::null())
  for ty, entries in grouped {
    match registry.get(ty) {
      Some(ent) => {
        let reps : Array[Json] = []
        for pair in entries {
          reps.push(pair.1)
        }
        let resolved = (ent.resolve)(reps, context)
        for j, pair in entries {
          if j < resolved.length() {
            out[pair.0] = resolved[j]
          }
        }
      }
      None => ()
    }
  }
  out
}
