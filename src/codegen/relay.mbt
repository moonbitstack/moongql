///|
/// Run the `gql` codegen CLI with the given command-line arguments.
pub async fn run(args : ArrayView[String]) -> Unit {
  @cli.run(Gql::{ }, args)
}

///|
/// Helpers for `#gql.scalar`, `#gql.directive`, `#gql.one_of` and `#gql.object`.
pub fn is_object_attr(name : String) -> Bool {
  name == "gql.type" || name == "gql.object"
}

///|
pub let scalar_spec : @attr.Spec = @attr.Spec::new("gql.scalar")
  .optional("name", Str)
  .optional("description", Str)
  .optional("specified_by", Str)

///|
pub let directive_spec : @attr.Spec = @attr.Spec::new("gql.directive")
  .optional("name", Str)
  .optional("description", Str)
  .optional("repeatable", Bool)
  .many("location", Str)

///|
pub let one_of_spec : @attr.Spec = @attr.Spec::new("gql.one_of")
  .optional("name", Str)
  .optional("description", Str)

///|
/// Emit code registering a Relay `Node` / `Connection` helper binding.
pub fn emit_relay_connection(name : String) -> String {
  let edge_name = name + "Edge"
  let conn_name = name + "Connection"
  (
    $|let _ = schema.object("\{edge_name}")
    $|  .field("cursor", @moongql.non_null(@moongql.named("String")))
    $|  .field("node", @moongql.non_null(@moongql.named("\{name}")))
    $|let _ = schema.object("\{conn_name}")
    $|  .field("edges", @moongql.non_null(@moongql.list(@moongql.non_null(@moongql.named("\{edge_name}")))))
    $|  .field("pageInfo", @moongql.non_null(@moongql.named("PageInfo")))
  )
}
