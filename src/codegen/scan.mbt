///|
/// `#gql.*` on structs, enums, fields, methods and free functions, turned into
/// `register(schema, resolvers)` and the `ToGql`／`FromGql` of each annotated
/// type. An enum whose constructors each wrap one `#gql.type` struct is a union
/// or an interface over those structs. `#gql.subscription` adds
/// `register_subscriptions`, and a type with a `key` adds `register_federation`.
pub struct Gql {}

///|
impl @gen.Generator for Gql with fn name(_) {
  "moongql"
}

///|
fn type_spec(name : String) -> @attr.Spec {
  let spec = @attr.Spec::new(name)
    .optional("name", Str)
    .optional("description", Str)
  if is_object_attr(name) {
    spec.optional("key", Str).optional("extended", Bool).optional("tag", Str)
  } else {
    spec
  }
}

///|
let field_spec : @attr.Spec = @attr.Spec::new("gql.field")
  .optional("name", Str)
  .optional("description", Str)
  .optional("deprecation_reason", Str)
  .optional("kind", Str)
  .many("permission", Str)
  .optional("shareable", Bool)
  .optional("inaccessible", Bool)
  .optional("external", Bool)
  .optional("override_from", Str)
  .optional("requires", Str)
  .optional("provides", Str)
  .optional("tag", Str)

///|
fn root_spec(name : String) -> @attr.Spec {
  @attr.Spec::new(name)
  .optional("name", Str)
  .optional("description", Str)
  .optional("deprecation_reason", Str)
  .many("permission", Str)
}

///|
let reference_spec : @attr.Spec = @attr.Spec::new("gql.reference")

///|
/// `#gql.enum`, `#gql.union`, and `#gql.interface` with the fields it names.
fn enum_spec(name : String) -> @attr.Spec {
  if name == "gql.interface" {
    type_spec(name).many("field", Str)
  } else {
    type_spec(name)
  }
}

///|
let skip_spec : @attr.Spec = @attr.Spec::new("gql.skip")

///|
fn at(attr : @attribute.Attribute, file : String) -> String {
  "\{file}:\{attr.loc.start.lnum}:\{attr.loc.start.column()}"
}

///|
/// The `#gql.*` attributes among `attrs`, refusing one that does not parse.
fn gql_attrs(
  attrs : @list.List[@attribute.Attribute],
  file : String,
) -> Array[@attribute.Attribute] raise {
  for attr in attrs {
    if @attr.name_of(attr) is None && attr.raw.has_prefix("#gql.") {
      fail("\{at(attr, file)}: `\{attr.raw}` does not parse as an annotation")
    }
  }
  @attr.under(attrs, "gql").filter(a => @attr.name_of(a) != Some("gql.sdl"))
}

///|
/// The one attribute among `found`, which must be one of `names`.
fn single(
  found : Array[@attribute.Attribute],
  names : Array[String],
  what : String,
  file : String,
) -> @attribute.Attribute? raise {
  for attr in found {
    guard @attr.name_of(attr) is Some(n) && names.contains(n) else {
      let n = @attr.name_of(attr).unwrap_or("?")
      fail("\{at(attr, file)}: `#\{n}` does not go on \{what}")
    }
  }
  match found {
    [] => None
    [one] => Some(one)
    [_, second, ..] => fail("\{at(second, file)}: one `#gql.*` per declaration")
  }
}

///|
/// The optional `name=`, `description=` and `deprecation_reason=` as labelled
/// arguments of a schema call.
fn labels(args : @attr.Args, keys : Array[String]) -> Array[String] {
  let out = []
  for key in keys {
    if args.str(key) is Some(v) {
      out.push("\{key}=\{quoted(v)}")
    }
  }
  out
}

///|
/// The generated file, built up declaration by declaration.
priv struct Out {
  known : Map[String, Known]
  // Each object's fields by GraphQL name, with the arguments and type they are
  // written with, for the interfaces built over them.
  field_types : Map[String, Map[String, (Array[String], String)]]
  scalars : Map[String, Unit]
  types : Array[String]
  // Unions and interfaces, registered once every object and its fields are.
  abstracts : Array[String]
  fields : Array[String]
  impls : Array[String]
  mut query : Bool
  mut mutation : Bool
  // What `register_subscriptions` runs.
  subscriptions : Array[String]
  // Field directives and entities, for `register_federation`.
  directives : Array[String]
  entities : Map[String, Entity]
}

///|
/// A type with a federation key, and how a representation becomes one.
priv struct Entity {
  name : String
  key : String
  extended : Bool
  external : Array[String]
  mut resolve : String?
}

///|
/// The federation directives written on a field, as calls.
fn federate(
  out : Out,
  owner : String,
  type_name : String,
  field : String,
  args : @attr.Args,
  where_ : String,
) -> Unit raise {
  let place = "\{quoted(type_name)}, \{quoted(field)}"
  if args.bool("shareable") is Some(true) {
    out.directives.push("federation.shareable(\{place})")
  }
  if args.bool("inaccessible") is Some(true) {
    out.directives.push("federation.inaccessible(\{place})")
  }
  if args.str("override_from") is Some(from) {
    out.directives.push("federation.override_(\{place}, from=\{quoted(from)})")
  }
  if args.str("tag") is Some(name) {
    out.directives.push("federation.tag_field(\{place}, name=\{quoted(name)})")
  }
  for key in ["requires", "provides"] {
    if args.str(key) is Some(fields) {
      out.directives.push(
        "federation.\{key}(\{place}, fields=\{quoted(fields)})",
      )
    }
  }
  if args.bool("external") is Some(true) {
    match out.entities.get(owner) {
      Some(entity) => entity.external.push(field)
      None => fail("\{where_}: `external` is for a type with a `key`")
    }
  }
}

///|
fn handle(name : String) -> String {
  "gql_" + camel(name).to_lower()
}

///|
/// A struct's fields: schema calls on `obj`, and the two conversions.
fn record(
  out : Out,
  name : String,
  known : Known,
  fields : Array[@gen.Field],
  public : Bool,
  where_ : String,
  file : String,
) -> Unit raise {
  let obj = handle(name)
  let writes = []
  let reads = []
  let keys : Map[String, Unit] = Map([])
  if known.shape == Object {
    writes.push("\"__typename\": \{quoted(known.name)}")
  }
  for field in fields {
    let attr = single(
      gql_attrs(field.attrs, file),
      ["gql.field", "gql.skip"],
      "a field",
      file,
    )
    let at_field = match attr {
      Some(a) => at(a, file)
      None => where_
    }
    let key = match attr {
      Some(a) if @attr.name_of(a) is Some("gql.skip") => {
        ignore(skip_spec.bind(a))
        field.name
      }
      _ => {
        let args = match attr {
          Some(a) => Some(field_spec.bind(a))
          None => None
        }
        let gql_name = match args {
          Some(a) => a.str("name").unwrap_or(camel(field.name))
          None => camel(field.name)
        }
        let kind = match args {
          Some(a) => a.str("kind")
          None => None
        }
        guard graphql_type(field.ty, out.known, kind, out.scalars) is Some(t) else {
          fail(
            "\{at_field}: field `\{field.name}`: `\{field.ty}` has no GraphQL type; give `#gql.field(kind=...)`",
          )
        }
        if known.shape == Input && output_core(field.ty, out.known) is Some(o) {
          fail(
            "\{at_field}: field `\{field.name}`: `\{o}` is an output type; an input field takes a `#gql.input` struct, an enum or a scalar",
          )
        }
        let extra = match args {
          Some(a) => labels(a, ["deprecation_reason", "description"])
          None => []
        }
        out.types.push(
          "\{obj}.field(\{[quoted(gql_name), t, ..extra].join(", ")})",
        )
        field_type(out, name, gql_name, [], t)
        if args is Some(a) {
          if !a.strs("permission").is_empty() {
            fail(
              "\{at_field}: a plain field has no resolver to guard; put `permission` on a method",
            )
          }
          federate(out, name, known.name, gql_name, a, at_field)
        }
        gql_name
      }
    }
    if keys.contains(key) || key == "__typename" {
      fail("\{at_field}: `\{name}` has two fields called `\{key}`")
    }
    keys.set(key, ())
    writes.push("\{quoted(key)}: @moongql.ToGql::to_gql(self.\{field.name})")
    reads.push("\{field.name}: @moongql.read(v, \{quoted(key)})")
  }
  let vis = if public { "pub " } else { "" }
  out.impls.push(
    (
      $|\{vis}impl @moongql.ToGql for \{name} with fn to_gql(self) {
      $|  { \{writes.join(", ")} }
      $|}
      $|
      $|\{vis}impl @moongql.FromGql for \{name} with fn from_gql(v) {
      $|  \{name}::{ \{reads.join(", ")} }
      $|}
    ),
  )
  if public {
    out.impls.push(extensions(name))
  }
}
