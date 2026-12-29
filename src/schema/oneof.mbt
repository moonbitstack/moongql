///|
/// GraphQL 2025 `@oneOf` input object support.
///
/// An `@oneOf` input object requires callers to supply **exactly one** field
/// whose value is non-null. This mirrors tagged union enums in MoonBit.
pub struct OneOfInput {
  name : String
  fields : Array[String]
  description : String?
}

///|
/// Create a `@oneOf` input object descriptor.
pub fn OneOfInput::new(
  name : String,
  fields : Array[String],
  description? : String,
) -> OneOfInput {
  { name, fields, description, }
}

///|
/// Render this `@oneOf` input object as GraphQL SDL with `@oneOf`.
pub fn OneOfInput::to_sdl(self : OneOfInput) -> String {
  let buf = StringBuilder()
  if self.description is Some(d) {
    buf.write_string("\"\"\"\n")
    buf.write_string(d)
    buf.write_string("\n\"\"\"\n")
  }
  buf.write_string("input ")
  buf.write_string(self.name)
  buf.write_string(" @oneOf {\n")
  for f in self.fields {
    buf.write_string("  ")
    buf.write_string(f)
    buf.write_string("\n")
  }
  buf.write_string("}")
  buf.to_string()
}

///|
/// Validate a JSON value against a GraphQL 2025 `@oneOf` input object's field names.
/// Returns `None` if valid, or `Some(error_message)` if violated:
/// - must be a JSON object
/// - must contain exactly one entry
/// - that entry's key must be one of `allowed_fields`
/// - that entry's value must not be `Null`
pub fn validate_one_of(
  type_name : String,
  allowed_fields : Array[String],
  value : Json,
) -> String? {
  match value {
    Object(map) => {
      if map.length() != 1 {
        return Some(
          "OneOf input object '\{type_name}' must specify exactly one field, got \{map.length()}",
        )
      }
      for k, v in map {
        if !allowed_fields.contains(k) {
          return Some(
            "OneOf input object '\{type_name}' does not define field '\{k}'",
          )
        }
        match v {
          Null =>
            return Some(
              "OneOf input object '\{type_name}' field '\{k}' must be non-null",
            )
          _ => ()
        }
      }
      None
    }
    _ =>
      Some(
        "OneOf input object '\{type_name}' expects a JSON object with exactly one non-null field",
      )
  }
}

///|
/// Register a `@oneOf` input object type into `Schema` with the `@oneOf` directive attached.
pub fn Schema::one_of_input(
  self : Schema,
  name : String,
  description? : String,
) -> ObjectType {
  let ty = self.input(name, description?)
  self.apply_type_directive(name, AppliedDirective::new("oneOf"))
  ty
}

///|
/// Whether a named type in `Schema` is marked with the GraphQL 2025 `@oneOf` directive.
pub fn Schema::is_one_of(self : Schema, name : String) -> Bool {
  self.type_has_directive(name, "oneOf")
}

///|
/// Validate a runtime JSON value against a named `Schema` input object marked `@oneOf`.
pub fn Schema::validate_one_of(
  self : Schema,
  name : String,
  value : Json,
) -> String? {
  if !self.is_one_of(name) {
    return None
  }
  match self.type_by_name(name) {
    Some(ty) => {
      let allowed : Array[String] = []
      for f in ty.fields {
        allowed.push(f.name)
      }
      validate_one_of(ty.name, allowed, value)
    }
    None => None
  }
}
