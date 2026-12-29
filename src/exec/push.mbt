///|
/// Streaming incremental delivery payload emitted by `@defer` / `@stream` execution.
pub(all) struct IncrementalPayload {
  payload : Json
  has_next : Bool
}

///|
/// Execute a GraphQL document with `@defer` / `@stream` and push each incremental
/// payload chunk to `on_chunk` as soon as it is ready.
/// Returns the total number of chunks emitted.
pub async fn execute_incremental_stream(
  schema : @schema.Schema,
  resolvers : Resolvers,
  query : String,
  on_chunk : (IncrementalPayload) -> Unit,
  variables~ : Map[String, Json] = Map([]),
  operation_name? : String,
  context~ : Json = Json::null(),
) -> Int32 {
  let chunks = execute_incremental(
    schema,
    resolvers,
    query,
    variables~,
    operation_name?,
    context~,
  )
  let total = chunks.length()
  for i, chunk in chunks {
    let has_next = i + 1 < total
    on_chunk({ payload: chunk, has_next, })
  }
  total
}
