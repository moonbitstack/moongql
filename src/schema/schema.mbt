///|
/// A GraphQL type reference: a scalar (`String`, `Int`, `Boolean`, `Float`, `ID`),
/// a named object type, or a non-null / list wrapper around another type.
#derive(Eq)
pub(all) enum GqlType {
  Scalar(String)
  Named(String)
  NonNull(GqlType)
  ListOf(GqlType)
}

///|
/// Render a type reference to GraphQL SDL notation (`String!`, `[User!]`, ...).
pub fn type_sdl(t : GqlType) -> String {
  match t {
    Scalar(s) => s
    Named(n) => n
    NonNull(inner) => type_sdl(inner) + "!"
    ListOf(inner) => "[" + type_sdl(inner) + "]"
  }
}

///|
/// A field on an object type: a name, an ordered list of arguments (each a
/// `(name, type)` pair), and the field's return type. A field with no arguments
/// prints as `name: Type`; with arguments it prints as `name(a: A, b: B): Type`.
pub(all) struct Field {
  name : String
  args : Array[(String, GqlType)]
  typ : GqlType
  arg_defaults : Map[String, Json]
  // An input object's field may name the value a caller who leaves it out gets;
  // an output field has no such thing.
  default_value : Json?
  deprecation_reason : String?
  description : String?
}

///|
/// A default value as SDL, read against the type it is a default for: a name that
/// is an enum value prints bare (`GUEST`, not `"GUEST"`), a value of an input
/// object prints its fields in the order the type declares them, and every other
/// value prints as JSON. The type is what tells the two apart — a JSON string is
/// an enum value in one position and a string in the next.
fn default_sdl(schema : Schema, ty : GqlType, v : Json) -> String {
  match ty {
    NonNull(inner) => default_sdl(schema, inner, v)
    ListOf(inner) =>
      match v {
        Array(items) =>
          "[" +
          items.map(item => default_sdl(schema, inner, item)).join(", ") +
          "]"
        _ => json_to_gql_literal(v)
      }
    Named(name) =>
      match (schema.enum_by_name(name), v) {
        (Some(_), String(s)) => s
        _ =>
          match (schema.type_by_name(name), v) {
            (Some(t), Object(given)) if t.kind is Input => {
              let parts : Array[String] = []
              for f in t.fields {
                if given.get(f.name) is Some(_) {
                  parts.push(
                    f.name + ": " + default_sdl(schema, f.typ, given[f.name]),
                  )
                }
              }
              "{" + parts.join(", ") + "}"
            }
            _ => json_to_gql_literal(v)
          }
      }
    Scalar(_) => json_to_gql_literal(v)
  }
}

///|
/// Render a single field to SDL, including its argument list when non-empty,
/// each argument's default value (`= v`), and its `@deprecated(reason:)`. The
/// description and the applied directives live on the schema, so they are the
/// printer's job (see `description_sdl` and `Schema::to_sdl`), not this one's.
/// The schema is what a default value is read against.
pub fn field_sdl(schema : Schema, f : Field) -> String {
  let mut out = "  " + f.name
  if f.args.length() > 0 {
    out = out + "("
    for i, arg in f.args {
      let (an, at) = arg
      if i > 0 {
        out = out + ", "
      }
      out = out + an + ": " + type_sdl(at)
      match f.arg_defaults.get(an) {
        Some(v) => out = out + " = " + default_sdl(schema, at, v)
        None => ()
      }
    }
    out = out + ")"
  }
  out = out + ": " + type_sdl(f.typ)
  match f.default_value {
    Some(v) => out = out + " = " + default_sdl(schema, f.typ, v)
    None => ()
  }
  match f.deprecation_reason {
    Some(r) => out + " @deprecated(reason: \"" + @lang.escape_string(r) + "\")"
    None => out
  }
}

///|
/// Render a description as the SDL string literal that precedes the element it
/// describes, followed by a newline — or the empty string when there is none (an
/// empty description is the same thing as no description, which is how
/// introspection reports it too). `indent` is the element's own indentation, in
/// levels of two spaces.
pub fn description_sdl(description : String?, indent~ : Int32 = 0) -> String {
  match description {
    None | Some("") => ""
    Some(d) => {
      let pad = StringBuilder()
      for _ in 0..<(indent * 2) {
        pad.write_char(' ')
      }
      pad.to_string() + "\"" + @lang.escape_string(d) + "\"\n"
    }
  }
}

///|
/// Which kind of composite type an `ObjectType` describes: an output `object`
/// (`type`), an `input` object, or an `interface`.
#derive(Eq)
pub(all) enum TypeKind {
  Object
  Input
  Interface
}

///|
/// A GraphQL composite type with an ordered set of fields. The same shape backs
/// output objects, input objects, and interfaces; `kind` selects the SDL keyword
/// and `interfaces` lists the interfaces an object implements.
pub(all) struct ObjectType {
  name : String
  fields : Array[Field]
  kind : TypeKind
  interfaces : Array[String]
  description : String?
}

///|
/// Add a field with no arguments to this type.
pub fn ObjectType::field(
  self : ObjectType,
  name : String,
  typ : GqlType,
  default? : Json,
  deprecation_reason? : String,
  description? : String,
) -> Unit {
  self.fields.push({
    name,
    args: [],
    typ,
    arg_defaults: Map([]),
    default_value: default,
    deprecation_reason,
    description,
  })
}

///|
/// Add a field carrying arguments to this type. Each argument is a `(name, type)`
/// pair and renders as `name(a: A, b: B): RetType`. `defaults` supplies default
/// values for arguments a query may omit (GraphQL field-argument defaults): an
/// absent argument takes its default, an explicitly-null one does not.
pub fn ObjectType::field_args(
  self : ObjectType,
  name : String,
  args : Array[(String, GqlType)],
  typ : GqlType,
  defaults~ : Array[(String, Json)] = [],
  default? : Json,
  deprecation_reason? : String,
  description? : String,
) -> Unit {
  self.fields.push({
    name,
    args,
    typ,
    arg_defaults: Map(defaults),
    default_value: default,
    deprecation_reason,
    description,
  })
}

///|
/// Declare that this object type implements a named interface. Implemented
/// interfaces render as `type Name implements A & B { ... }`.
pub fn ObjectType::implements(self : ObjectType, name : String) -> Unit {
  self.interfaces.push(name)
}

///|
/// A GraphQL enum type: a name, an ordered list of value names, and each value's
/// `@deprecated` reason keyed by value name (mirroring `Field.arg_defaults`).
pub(all) struct EnumType {
  name : String
  values : Array[String]
  deprecations : Map[String, String]
  description : String?
  value_descriptions : Map[String, String]
}

///|
/// A GraphQL union type: a name and the ordered names of its member object types.
/// A value at a union position is resolved to one member via its `__typename`,
/// and only inline/named fragments on member types (plus `__typename`) may select
/// into it.
pub(all) struct UnionType {
  name : String
  members : Array[String]
  description : String?
}

///|
/// A custom scalar type and its two coercion hooks: `serialize` maps a resolved
/// value to its output JSON, and `parse_value` maps an input JSON value (an
/// argument or a variable) to the value a resolver sees. Both default to identity
/// when a scalar only renames an existing representation.
pub(all) struct ScalarType {
  name : String
  serialize : (Json) -> Json
  parse_value : (Json) -> Json
  spec_url : String?
  description : String?
}

///|
/// A code-first GraphQL schema: composite types (objects, inputs, interfaces),
/// enum types, plus the names of the root operation types. `query` is required;
/// `mutation` and `subscription` are optional (a schema without them cannot run
/// operations of that kind).
pub struct Schema {
  types : Array[ObjectType]
  enums : Array[EnumType]
  unions : Array[UnionType]
  scalars : Array[ScalarType]
  mut query : String
  mut mutation : String?
  mut subscription : String?
  // Applied directives (directive uses) recorded against a "Type.field" key, a
  // type name, and the schema itself, plus the definitions of user directives.
  field_directives : Map[String, Array[AppliedDirective]]
  type_directives : Map[String, Array[AppliedDirective]]
  schema_directives : Array[AppliedDirective]
  directive_defs : Array[DirectiveDef]
}

///|
/// Create an empty schema whose root query type is `query` (default `Query`),
/// with no mutation or subscription root until `set_mutation` / `set_subscription`
/// name them.
pub fn Schema::new(query~ : String = "Query") -> Schema {
  {
    types: [],
    enums: [],
    unions: [],
    scalars: [],
    query,
    mutation: None,
    subscription: None,
    field_directives: Map([]),
    type_directives: Map([]),
    schema_directives: [],
    directive_defs: [],
  }
}
