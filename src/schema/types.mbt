///|
/// Name the root mutation type; it must also be declared with `object`.
pub fn Schema::set_mutation(self : Schema, name : String) -> Unit {
  self.mutation = Some(name)
}

///|
/// Name the root subscription type; it must also be declared with `object`.
pub fn Schema::set_subscription(self : Schema, name : String) -> Unit {
  self.subscription = Some(name)
}

///|
/// Look up a declared composite type (object / input / interface) by name.
pub fn Schema::type_by_name(self : Schema, name : String) -> ObjectType? {
  for t in self.types {
    if t.name == name {
      return Some(t)
    }
  }
  None
}

///|
/// Look up a declared enum type by name.
pub fn Schema::enum_by_name(self : Schema, name : String) -> EnumType? {
  for e in self.enums {
    if e.name == name {
      return Some(e)
    }
  }
  None
}

///|
/// Declare a union type over the named member object types. Renders as
/// `union Name = A | B`, preceded by `description` when one is given.
pub fn Schema::union(
  self : Schema,
  name : String,
  members : Array[String],
  description? : String,
) -> Unit {
  self.unions.push({ name, members, description, })
}

///|
/// Look up a declared union type by name.
pub fn Schema::union_by_name(self : Schema, name : String) -> UnionType? {
  for u in self.unions {
    if u.name == name {
      return Some(u)
    }
  }
  None
}

///|
/// Register a custom scalar with its `serialize` / `parse_value` hooks. Both
/// default to identity, which is enough for a scalar that only renames JSON it
/// already carries (a `DateTime` stored as an ISO string, say).
pub fn Schema::scalar(
  self : Schema,
  name : String,
  serialize~ : (Json) -> Json = fn(x) { x },
  parse_value~ : (Json) -> Json = fn(x) { x },
  spec_url? : String,
  description? : String,
) -> Unit {
  self.scalars.push({ name, serialize, parse_value, spec_url, description, })
}

///|
/// Look up a registered custom scalar by name.
pub fn Schema::scalar_by_name(self : Schema, name : String) -> ScalarType? {
  for s in self.scalars {
    if s.name == name {
      return Some(s)
    }
  }
  None
}

///|
/// Look up a field on this type by its name.
pub fn ObjectType::field_by_name(self : ObjectType, name : String) -> Field? {
  for f in self.fields {
    if f.name == name {
      return Some(f)
    }
  }
  None
}

///|
/// The base named type a possibly-wrapped type refers to (unwrapping `!`/`[]`).
pub fn GqlType::named_base(self : GqlType) -> String {
  match self {
    Scalar(s) => s
    Named(n) => n
    NonNull(inner) => inner.named_base()
    ListOf(inner) => inner.named_base()
  }
}

///|
/// Declare an output object type and return it so fields can be added. The type
/// is registered by reference, so later `.field(...)` calls are seen.
pub fn Schema::object(
  self : Schema,
  name : String,
  description? : String,
) -> ObjectType {
  let o : ObjectType = {
    name,
    fields: [],
    kind: Object,
    interfaces: [],
    description,
  }
  self.types.push(o)
  o
}

///|
/// Declare an input object type and return it so fields can be added. Renders as
/// `input Name { ... }`.
pub fn Schema::input(
  self : Schema,
  name : String,
  description? : String,
) -> ObjectType {
  let o : ObjectType = {
    name,
    fields: [],
    kind: Input,
    interfaces: [],
    description,
  }
  self.types.push(o)
  o
}

///|
/// Declare an interface type and return it so fields can be added. Renders as
/// `interface Name { ... }`; objects declare conformance via `implements`.
pub fn Schema::interface(
  self : Schema,
  name : String,
  description? : String,
) -> ObjectType {
  let o : ObjectType = {
    name,
    fields: [],
    kind: Interface,
    interfaces: [],
    description,
  }
  self.types.push(o)
  o
}

///|
/// Declare an enum type with an ordered set of value names. Renders as
/// `enum Name { A B }` with one value per line. `deprecated` marks individual
/// values `@deprecated`, each a `(value, reason)` pair (as `field_args` takes
/// argument defaults), surfacing in introspection's `isDeprecated`.
pub fn Schema::enum_(
  self : Schema,
  name : String,
  values : Array[String],
  deprecated~ : Array[(String, String)] = [],
  description? : String,
  descriptions~ : Array[(String, String)] = [],
) -> Unit {
  self.enums.push({
    name,
    values,
    deprecations: Map(deprecated),
    description,
    value_descriptions: Map(descriptions),
  })
}

///|
/// The SDL keyword introducing a composite type of the given kind.
pub fn kind_keyword(k : TypeKind) -> String {
  match k {
    Object => "type"
    Input => "input"
    Interface => "interface"
  }
}

///|
/// Every directive the schema declares, in the order they were registered. This
/// is the definition side of `__schema { directives }`, for a caller that wants
/// the locations and the arguments rather than the introspected JSON.
pub fn Schema::directives(self : Schema) -> Array[DirectiveDef] {
  self.directive_defs.copy()
}

///|
/// Render a directive definition to SDL: `directive @name(a: A) repeatable on
/// LOCATION | LOCATION`. A definition is what a `Schema::directive` call
/// registers; the places a directive is *used* are `AppliedDirective`s, which
/// `applied_directive_sdl` renders.
pub fn directive_def_sdl(schema : Schema, d : DirectiveDef) -> String {
  let mut out = "directive @" + d.name
  if d.args.length() > 0 {
    out = out + "("
    for i, a in d.args {
      if i > 0 {
        out = out + ", "
      }
      out = out + a.0 + ": " + type_sdl(a.1)
      match d.arg_defaults.get(a.0) {
        Some(v) => out = out + " = " + default_sdl(schema, a.1, v)
        None => ()
      }
    }
    out = out + ")"
  }
  if d.is_repeatable {
    out = out + " repeatable"
  }
  out = out + " on "
  for i, loc in d.locations {
    if i > 0 {
      out = out + " | "
    }
    out = out + loc
  }
  out
}

///|
/// Emit the schema as GraphQL SDL: a `schema { query: ... }` block, then one
/// block per directive definition, then one block per composite type
/// (`type` / `input` / `interface`, with `implements` and field arguments), then
/// one block per enum, union and scalar type. Every element carries its
/// description, its `@deprecated(reason:)`, its arguments' default values and
/// its applied directives, so that `Schema::of_sdl` reading this text back
/// yields the same schema (§3).
pub fn Schema::to_sdl(self : Schema) -> String {
  let mut out = "schema" +
    applied_directives_sdl(self.schema_directives) +
    " {\n  query: " +
    self.query +
    "\n"
  // A schema that sets a mutation or subscription root has to say so, or its SDL
  // describes a different schema from the one that runs.
  if self.mutation is Some(m) {
    out = out + "  mutation: " + m + "\n"
  }
  if self.subscription is Some(sub) {
    out = out + "  subscription: " + sub + "\n"
  }
  out = out + "}\n\n"
  for d in self.directive_defs {
    out = out +
      description_sdl(d.description) +
      directive_def_sdl(self, d) +
      "\n\n"
  }
  for obj in self.types {
    out = out + description_sdl(obj.description)
    out = out + kind_keyword(obj.kind) + " " + obj.name
    if obj.interfaces.length() > 0 {
      out = out + " implements "
      for i, iface in obj.interfaces {
        if i > 0 {
          out = out + " & "
        }
        out = out + iface
      }
    }
    out = out + applied_directives_sdl(self.type_applied_directives(obj.name))
    out = out + " {\n"
    for f in obj.fields {
      out = out + description_sdl(f.description, indent=1)
      out = out +
        field_sdl(self, f) +
        applied_directives_sdl(self.field_applied_directives(obj.name, f.name)) +
        "\n"
    }
    out = out + "}\n\n"
  }
  for en in self.enums {
    out = out + description_sdl(en.description)
    out = out +
      "enum " +
      en.name +
      applied_directives_sdl(self.type_applied_directives(en.name)) +
      " {\n"
    for v in en.values {
      out = out + description_sdl(en.value_descriptions.get(v), indent=1)
      out = out + "  " + v
      match en.deprecations.get(v) {
        Some(r) =>
          out = out + " @deprecated(reason: \"" + @lang.escape_string(r) + "\")"
        None => ()
      }
      out = out + "\n"
    }
    out = out + "}\n\n"
  }
  for un in self.unions {
    out = out + description_sdl(un.description)
    out = out +
      "union " +
      un.name +
      applied_directives_sdl(self.type_applied_directives(un.name)) +
      " = "
    for i, m in un.members {
      if i > 0 {
        out = out + " | "
      }
      out = out + m
    }
    out = out + "\n\n"
  }
  for sc in self.scalars {
    out = out + description_sdl(sc.description)
    out = out +
      "scalar " +
      sc.name +
      applied_directives_sdl(self.type_applied_directives(sc.name))
    match sc.spec_url {
      Some(u) =>
        out = out + " @specifiedBy(url: \"" + @lang.escape_string(u) + "\")"
      None => ()
    }
    out = out + "\n\n"
  }
  out
}

///|
pub extend GqlType with Eq::{not_equal, equal}

///|
pub extend TypeKind with Eq::{not_equal, equal}
