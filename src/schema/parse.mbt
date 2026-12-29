///|
/// Consume `schema @dir { query: Q mutation: M }`.
fn SdlCursor::schema_def(
  self : SdlCursor,
  schema : Schema,
) -> Unit raise @lang.Refused {
  for d in self.directives() {
    schema.apply_schema_directive(d)
  }
  self.take(@lang.BraceL, "'{' to open the schema definition") |> ignore
  while self.until(@lang.BraceR) {
    let root = self.name("a root operation type")
    self.take(@lang.Colon, "':' before a root operation type") |> ignore
    let name = self.name("a root operation type name")
    match root {
      "query" => schema.query = name
      "mutation" => schema.set_mutation(name)
      "subscription" => schema.set_subscription(name)
      _ =>
        raise @lang.refused(
          "expected query, mutation or subscription, got '\{root}'",
          { line: self.peek().line, col: self.peek().col, },
        )
    }
  }
  self.take(@lang.BraceR, "'}' to close the schema definition") |> ignore
}

///|
/// Consume a `type` / `input` / `interface` block: its name, `implements`,
/// directives and field definitions. An `extend` merges fields into the type of
/// the same name when one is already declared.
fn SdlCursor::composite(
  self : SdlCursor,
  schema : Schema,
  kind : TypeKind,
  description : String?,
  _extends : Bool,
) -> Unit raise @lang.Refused {
  let name = self.name("a type name")
  let interfaces : Array[String] = []
  if self.word("implements") {
    if self.at(@lang.Amp) {
      self.bump() |> ignore
    }
    interfaces.push(self.name("an interface name"))
    while self.at(@lang.Amp) {
      self.bump() |> ignore
      interfaces.push(self.name("an interface name"))
    }
  }
  for d in self.directives() {
    schema.apply_type_directive(name, d)
  }
  self.take(@lang.BraceL, "'{' to open type " + name) |> ignore
  let fields : Array[Field] = []
  while self.until(@lang.BraceR) {
    let fdesc = self.description()
    let fname = self.name("a field name")
    let mut fargs : Array[(String, GqlType)] = []
    let mut fdefaults : Map[String, Json] = Map([])
    if self.at(@lang.ParenL) {
      let (a, d) = self.arguments()
      fargs = a
      fdefaults = d
    }
    self.take(@lang.Colon, "':' before a field type") |> ignore
    let ftyp = self.type_ref()
    // An input field may carry a default value; an output field cannot.
    let fdefault = if kind is Input && self.at(@lang.Equals) {
      self.bump() |> ignore
      Some(self.value())
    } else {
      None
    }
    let mut deprecation_reason : String? = None
    let applied : Array[AppliedDirective] = []
    for d in self.directives() {
      if d.name == "deprecated" {
        deprecation_reason = Some(deprecated_reason_of(d))
      } else {
        applied.push(d)
      }
    }
    fields.push({
      name: fname,
      args: fargs,
      typ: ftyp,
      arg_defaults: fdefaults,
      default_value: fdefault,
      deprecation_reason,
      description: fdesc,
    })
    for d in applied {
      schema.apply_field_directive(name, fname, d)
    }
  }
  self.take(@lang.BraceR, "'}' to close type " + name) |> ignore
  let target = match schema.type_by_name(name) {
    Some(t) => t
    None => {
      let o : ObjectType = {
        name,
        fields: [],
        kind,
        interfaces: [],
        description,
      }
      schema.types.push(o)
      o
    }
  }
  for i in interfaces {
    target.interfaces.push(i)
  }
  for f in fields {
    target.fields.push(f)
  }
}

///|
/// Consume an `enum` block: its values, with each value's description and
/// `@deprecated(reason:)`.
fn SdlCursor::enum_def(
  self : SdlCursor,
  schema : Schema,
  description : String?,
) -> Unit raise @lang.Refused {
  let name = self.name("an enum type name")
  for d in self.directives() {
    schema.apply_type_directive(name, d)
  }
  self.take(@lang.BraceL, "'{' to open enum " + name) |> ignore
  let values : Array[String] = []
  let deprecations : Map[String, String] = Map([])
  let value_descriptions : Map[String, String] = Map([])
  while self.until(@lang.BraceR) {
    let vdesc = self.description()
    let v = self.name("an enum value")
    let mut deprecated : String? = None
    for d in self.directives() {
      if d.name == "deprecated" {
        deprecated = Some(deprecated_reason_of(d))
      }
    }
    values.push(v)
    match deprecated {
      Some(r) => deprecations[v] = r
      None => ()
    }
    match vdesc {
      Some(x) => value_descriptions[v] = x
      None => ()
    }
  }
  self.take(@lang.BraceR, "'}' to close enum " + name) |> ignore
  match schema.enum_by_name(name) {
    Some(e) =>
      for v in values {
        e.values.push(v)
      }
    None =>
      schema.enums.push({
        name,
        values,
        deprecations,
        description,
        value_descriptions,
      })
  }
}

///|
/// Consume `union Name @dir = A | B`, tolerating a leading `|`.
fn SdlCursor::union_def(
  self : SdlCursor,
  schema : Schema,
  description : String?,
) -> Unit raise @lang.Refused {
  let name = self.name("a union type name")
  for d in self.directives() {
    schema.apply_type_directive(name, d)
  }
  self.take(@lang.Equals, "'=' before the union member types") |> ignore
  let members : Array[String] = []
  if self.at(@lang.Pipe) {
    self.bump() |> ignore
  }
  members.push(self.name("a union member type name"))
  while self.at(@lang.Pipe) {
    self.bump() |> ignore
    members.push(self.name("a union member type name"))
  }
  match schema.union_by_name(name) {
    Some(u) =>
      for m in members {
        u.members.push(m)
      }
    None => schema.unions.push({ name, members, description, })
  }
}

///|
/// Consume `scalar Name @specifiedBy(url: "...")`.
fn SdlCursor::scalar_def(
  self : SdlCursor,
  schema : Schema,
  description : String?,
) -> Unit raise @lang.Refused {
  let name = self.name("a scalar type name")
  let mut spec_url : String? = None
  for d in self.directives() {
    if d.name == "specifiedBy" {
      spec_url = Some(specified_url_of(d))
    } else {
      schema.apply_type_directive(name, d)
    }
  }
  schema.scalars.push({
    name,
    serialize: fn(x) { x },
    parse_value: fn(x) { x },
    spec_url,
    description,
  })
}

///|
/// Consume `directive @name(a: A) repeatable on LOCATION | LOCATION`. An
/// executable hook cannot come from text, so a definition read back carries
/// none.
fn SdlCursor::directive_def(
  self : SdlCursor,
  schema : Schema,
  description : String?,
) -> Unit raise @lang.Refused {
  self.take(@lang.At, "'@' before a directive name") |> ignore
  let name = self.name("a directive name")
  let mut args : Array[(String, GqlType)] = []
  let mut defaults : Map[String, Json] = Map([])
  if self.at(@lang.ParenL) {
    let (a, d) = self.arguments()
    args = a
    defaults = d
  }
  let is_repeatable = self.word("repeatable")
  if !self.word("on") {
    let t = self.peek()
    raise @lang.refused("expected 'on' before the locations", {
      line: t.line,
      col: t.col,
    })
  }
  let locations : Array[String] = []
  locations.push(self.name("a directive location"))
  while self.at(@lang.Pipe) {
    self.bump() |> ignore
    locations.push(self.name("a directive location"))
  }
  schema.directive_defs.push({
    name,
    description,
    locations,
    args,
    arg_defaults: defaults,
    is_repeatable,
    on_field: None,
  })
}

///|
/// Build a schema from a type-system document (SDL), the inverse of `to_sdl`.
/// A document that is not a well-formed type-system definition raises
/// `Refused` carrying the line and column of the token that stopped it.
///
/// The hooks SDL cannot carry come back as the identity: a custom scalar's
/// `serialize` / `parse_value`, and a directive definition's `on_field`.
///
/// ```mbt nocheck
/// let s = Schema::of_sdl(
///   (
///     #|schema { query: Query }
///     #|
///     #|"The root of everything."
///     #|type Query {
///     #|  "Greets you."
///     #|  hello(name: String = "world"): String!
///     #|}
///   ),
/// )
/// // s.type_by_name("Query") carries the description and the default value.
/// ```
pub fn Schema::of_sdl(text : String) -> Schema raise @lang.Refused {
  let schema = Schema::new()
  schema.add_sdl(text)
  schema
}

///|
/// Add the definitions in `text` to this schema, beside what it already has, so a schema can be
/// part SDL and part built in code.
pub fn Schema::add_sdl(
  self : Schema,
  text : String,
) -> Unit raise @lang.Refused {
  let cur = SdlCursor::of(text)
  while cur.until(@lang.Eof) {
    cur.definition(self)
  }
  // With no `schema` block the roots go by their default names (§3.3.1).
  if self.mutation is None && self.type_by_name("Mutation") is Some(_) {
    self.set_mutation("Mutation")
  }
  if self.subscription is None && self.type_by_name("Subscription") is Some(_) {
    self.set_subscription("Subscription")
  }
}
