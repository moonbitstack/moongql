///|
/// MCP tool annotation hints derived from a GraphQL root operation type.
#derive(Eq)
pub(all) struct ToolHint {
  read_only : Bool
  idempotent : Bool
  destructive : Bool
}

///|
/// Derive MCP `ToolAnnotations` hints for a GraphQL operation kind.
/// - `query`: read-only and idempotent
/// - `mutation`: not read-only, destructive hint enabled
pub fn tool_hint_for(is_mutation : Bool) -> ToolHint {
  if is_mutation {
    { read_only: false, idempotent: false, destructive: true, }
  } else {
    { read_only: true, idempotent: true, destructive: false, }
  }
}

///|
/// Serialize a `ToolHint` into the standard MCP `annotations` JSON object.
pub fn ToolHint::to_json(self : ToolHint) -> Json {
  Json(
    Map([
      ("readOnlyHint", Json(self.read_only)),
      ("idempotentHint", Json(self.idempotent)),
      ("destructiveHint", Json(self.destructive)),
    ]),
  )
}

///|
/// Build an MCP JSON Schema `outputSchema` object from a GraphQL output type name.
pub fn output_schema_for(schema : @schema.Schema, type_name : String) -> Json {
  let props : Map[String, Json] = Map([])
  match schema.type_by_name(type_name) {
    Some(obj) =>
      for f in obj.fields {
        props[f.name] = Json(Map([("type", Json(gql_to_json_type(f.typ)))]))
      }
    None => ()
  }
  Json(Map([("type", Json("object")), ("properties", Json(props))]))
}

///|
fn gql_to_json_type(ty : @schema.GqlType) -> String {
  match ty {
    @schema.NonNull(inner) => gql_to_json_type(inner)
    @schema.ListOf(_) => "array"
    @schema.Scalar(n) | @schema.Named(n) =>
      match n {
        "Int" => "integer"
        "Float" => "number"
        "Boolean" => "boolean"
        "String" | "ID" | "Int64" => "string"
        _ => "object"
      }
  }
}
