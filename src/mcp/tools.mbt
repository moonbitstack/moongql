///|
/// What a tool call answers: the JSON as the model reads it, marked as an error
/// when the response carries one — a GraphQL response with `errors` is a failed
/// call, and a client that reads `isError` should see it that way.
fn tool_result(value : Json) -> @moonmcp.ToolResult raise @moonmcp.McpError {
  let text = @moonjson.dumps(value)
  match value {
    Object(m) => {
      let failed = m.get("errors") is Some(_)
      @moonmcp.ToolResult::new(
        content=[@moonmcp.text_block(text)],
        structured_content=m,
        is_error=failed,
      )
    }
    _ => @moonmcp.ToolResult::new(content=[@moonmcp.text_block(text)])
  }
}

///|
/// The tools of one root type, in the order the schema declares them.
fn root_fields(schema : @schema.Schema, root : String) -> Array[@schema.Field] {
  match schema.type_by_name(root) {
    Some(t) => t.fields
    None => []
  }
}

///|
/// Answer one tool call: build the document the field needs, run it, and hand
/// back the field's value — or the whole response when it failed, so the error
/// and the path to it arrive together.
async fn Mcp::answer(
  self : Mcp,
  root : String,
  field : @schema.Field,
  args : Map[String, Json],
) -> Json {
  let decls : Array[String] = []
  let calls : Array[String] = []
  let variables : Map[String, Json] = Map([])
  for i, a in field.args {
    let name = "a" + i.to_string()
    decls.push("$" + name + ": " + type_sdl(a.1))
    calls.push(a.0 + ": $" + name)
    // An argument the caller left out is left out of the variables too: a
    // missing variable is "not supplied", which is what lets the field's own
    // default apply, while an explicit null would override it.
    match args.get(a.0) {
      Some(v) => variables[name] = v
      None => ()
    }
  }
  let selection = self.selection(field.typ, self.exposure.depth)
  let call = if calls.is_empty() {
    field.name + " " + selection
  } else {
    field.name + "(" + calls.join(", ") + ") " + selection
  }
  let document = if decls.is_empty() {
    keyword(root) + " " + "{ " + call + " }"
  } else {
    keyword(root) + " tool(" + decls.join(", ") + ") { " + call + " }"
  }
  let answer = @exec.execute_async(
    self.schema,
    self.resolvers,
    document,
    variables~,
  )
  match answer {
    Object(m) =>
      match m.get("errors") {
        Some(_) => answer
        None =>
          match m.get("data") {
            Some(Object(data)) => data.get(field.name).unwrap_or(answer)
            _ => answer
          }
      }
    _ => answer
  }
}

///|
/// The operation keyword of a root type's document.
fn keyword(root : String) -> String {
  if root == "Query" {
    "query"
  } else {
    "mutation"
  }
}

///|
/// Run a document the caller wrote. Without `writes`, only a query operation is
/// accepted: a tool that runs arbitrary documents is not a reason to let one
/// mutate the data behind them.
async fn Mcp::run_document(
  self : Mcp,
  args : Map[String, Json],
  writes~ : Bool,
) -> Json {
  let document = match args.get("query") {
    Some(String(q)) => q
    _ => return failure("the `query` argument must be a string")
  }
  if !writes {
    let parsed : @lang.Document = @lang.parse(document) catch {
      e => return failure(@lang.refusal(e).message)
    }
    for def in parsed.definitions {
      if def is @lang.OperationDef(op) {
        if op.operation is @lang.Mutation {
          return failure(
            "this server exposes read-only tools; a mutation is not one of them",
          )
        }
      }
    }
  }
  let variables : Map[String, Json] = match args.get("variables") {
    Some(Object(v)) => v
    _ => Map([])
  }
  let operation_name : String? = match args.get("operationName") {
    Some(String(n)) => Some(n)
    _ => None
  }
  @exec.execute_async(
    self.schema,
    self.resolvers,
    document,
    variables~,
    operation_name?,
  )
}

///|
/// A refusal the agent can read and correct itself from.
fn failure(message : String) -> Json {
  jobj([("errors", Json([jobj([("message", Json(message))])]))])
}

///|
/// The input schema of a tool built from a field: one property per argument, and
/// the arguments without a default listed as required.
fn Mcp::input_schema(self : Mcp, field : @schema.Field) -> Json {
  let properties : Map[String, Json] = Map([])
  let required : Array[Json] = []
  for a in field.args {
    let mut schema = json_schema(self.schema, a.1)
    match a.1 {
      NonNull(_) =>
        if field.arg_defaults.get(a.0) is None {
          required.push(Json(a.0))
        }
      _ => ()
    }
    match field.arg_defaults.get(a.0) {
      Some(d) => schema = with_entry(schema, "default", d)
      None => ()
    }
    properties[a.0] = schema
  }
  let entries : Array[(String, Json)] = [
    ("type", Json("object")),
    ("properties", Json(properties)),
  ]
  if !required.is_empty() {
    entries.push(("required", Json(required)))
  }
  jobj(entries)
}

///|
/// The input schema of the document tool.
fn document_schema() -> Json {
  let properties = jobj([
    (
      "query",
      jobj([
        ("type", Json("string")),
        ("description", Json("A GraphQL document.")),
      ]),
    ),
    (
      "variables",
      jobj([
        ("type", Json("object")),
        ("description", Json("Values for the document's variables.")),
      ]),
    ),
    (
      "operationName",
      jobj([
        ("type", Json("string")),
        (
          "description",
          Json("Which operation to run, when the document has several."),
        ),
      ]),
    ),
  ])
  jobj([
    ("type", Json("object")),
    ("properties", Json(properties)),
    ("required", Json([Json("query")])),
  ])
}

///|
/// A JSON Schema for one input position of a GraphQL type.
fn json_schema(schema : @schema.Schema, t : @schema.GqlType) -> Json {
  match t {
    NonNull(inner) => json_schema(schema, inner)
    ListOf(inner) =>
      jobj([("type", Json("array")), ("items", json_schema(schema, inner))])
    Scalar(name) => scalar_schema(name)
    Named(name) =>
      match schema.enum_by_name(name) {
        Some(e) => {
          let values : Array[Json] = []
          for v in e.values {
            values.push(Json(v))
          }
          let entries : Array[(String, Json)] = [
            ("type", Json("string")),
            ("enum", Json(values)),
          ]
          match e.description {
            Some(d) => entries.push(("description", Json(d)))
            None => ()
          }
          jobj(entries)
        }
        None =>
          match schema.type_by_name(name) {
            Some(t) =>
              if t.kind is @schema.Input {
                input_object_schema(schema, t)
              } else {
                // An object type cannot be an input; the field could not have
                // been declared this way, so the schema is the one to blame.
                jobj([])
              }
            None => jobj([])
          }
      }
  }
}

///|
/// The JSON type behind a GraphQL scalar. A custom scalar is left unconstrained:
/// the schema says what it means, JSON Schema does not have to guess.
fn scalar_schema(name : String) -> Json {
  let kind = match name {
    "Int" => "integer"
    "Float" => "number"
    "Boolean" => "boolean"
    "String" | "ID" => "string"
    "Int64" => "integer"
    _ => ""
  }
  if kind == "" {
    jobj([])
  } else {
    jobj([("type", Json(kind))])
  }
}

///|
/// The JSON Schema of an input object: its fields' schemas, and the ones that
/// carry no default listed as required.
fn input_object_schema(schema : @schema.Schema, t : @schema.ObjectType) -> Json {
  let properties : Map[String, Json] = Map([])
  let required : Array[Json] = []
  for f in t.fields {
    let mut inner = json_schema(schema, f.typ)
    match f.description {
      Some(d) => inner = with_entry(inner, "description", Json(d))
      None => ()
    }
    match f.default_value {
      Some(d) => inner = with_entry(inner, "default", d)
      None => ()
    }
    properties[f.name] = inner
    match f.typ {
      NonNull(_) => if f.default_value is None { required.push(Json(f.name)) }
      _ => ()
    }
  }
  let entries : Array[(String, Json)] = [
    ("type", Json("object")),
    ("properties", Json(properties)),
  ]
  match t.description {
    Some(d) => entries.push(("description", Json(d)))
    None => ()
  }
  if !required.is_empty() {
    entries.push(("required", Json(required)))
  }
  jobj(entries)
}

///|
/// A type as SDL writes it: `[User!]!`.
fn type_sdl(t : @schema.GqlType) -> String {
  match t {
    Scalar(name) => name
    Named(name) => name
    NonNull(inner) => type_sdl(inner) + "!"
    ListOf(inner) => "[" + type_sdl(inner) + "]"
  }
}
