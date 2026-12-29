///|
/// GraphQL introspection (spec §4): answer `__schema`, `__type` and `__typename`
/// from the schema. The introspection type system (`__Schema`, `__Type`,
/// `__Field`, `__InputValue`, `__EnumValue`, `__Directive`) is defined here as
/// synthetic `ObjectType`s so the executor's normal field-completion machinery
/// can walk an introspection selection set, while the data is materialised as
/// JSON that the default resolver reads through.

///|
/// The introspection `__TypeKind` enum name for a type name in this schema.
fn Exec::type_kind(self : Exec, name : String) -> String {
  if @schema.is_builtin_scalar(name) {
    return "SCALAR"
  }
  match self.schema.type_by_name(name) {
    Some(t) =>
      match t.kind {
        Object => "OBJECT"
        Input => "INPUT_OBJECT"
        Interface => "INTERFACE"
      }
    None =>
      if self.schema.enum_by_name(name) is Some(_) {
        "ENUM"
      } else if self.schema.union_by_name(name) is Some(_) {
        "UNION"
      } else {
        "SCALAR"
      }
  }
}

///|
/// A shallow `__Type` reference: `{ kind, name, ofType: null }` with the detail
/// fields null. Used wherever introspection points at a type by reference
/// (`ofType`, `queryType`, a field's `type`, interface / possibleType entries).
fn Exec::named_type_ref(self : Exec, name : String) -> Json {
  jobj([
    ("kind", Json(self.type_kind(name))),
    ("name", Json(name)),
    ("description", Json::null()),
    ("fields", Json::null()),
    ("interfaces", Json::null()),
    ("possibleTypes", Json::null()),
    ("enumValues", Json::null()),
    ("inputFields", Json::null()),
    ("ofType", Json::null()),
  ])
}

///|
/// A `__Type` wrapper reference (`NON_NULL` / `LIST`) around `of_type`.
fn wrapper_ref(kind : String, of_type : Json) -> Json {
  jobj([
    ("kind", Json(kind)),
    ("name", Json::null()),
    ("description", Json::null()),
    ("fields", Json::null()),
    ("interfaces", Json::null()),
    ("possibleTypes", Json::null()),
    ("enumValues", Json::null()),
    ("inputFields", Json::null()),
    ("ofType", of_type),
  ])
}

///|
/// The introspection `__Type` reference for a possibly-wrapped `GqlType`,
/// nesting `ofType` for each `!` / `[]` wrapper.
fn Exec::type_ref_json(self : Exec, t : @schema.GqlType) -> Json {
  match t {
    NonNull(inner) => wrapper_ref("NON_NULL", self.type_ref_json(inner))
    ListOf(inner) => wrapper_ref("LIST", self.type_ref_json(inner))
    Scalar(n) => self.named_type_ref(n)
    Named(n) => self.named_type_ref(n)
  }
}

///|
/// Materialise a `__InputValue` for an argument or input field. `default` is the
/// GraphQL literal the spec asks for — a string, not the JSON value — because that
/// is what codegen and GraphiQL render back into a query.
fn Exec::input_value_json(
  self : Exec,
  name : String,
  typ : @schema.GqlType,
  default? : Json,
  description~ : String = "",
) -> Json {
  jobj([
    ("name", Json(name)),
    (
      "description",
      if description == "" {
        Json::null()
      } else {
        Json(description)
      },
    ),
    ("type", self.type_ref_json(typ)),
    (
      "defaultValue",
      match default {
        Some(d) => Json(@schema.json_to_gql_literal(d))
        None => Json::null()
      },
    ),
  ])
}

///|
/// Materialise a `__Field` for an output field.
fn Exec::field_json(self : Exec, f : @schema.Field) -> Json {
  let args : Array[Json] = []
  for a in f.args {
    let default = f.arg_defaults.get(a.0)
    args.push(self.input_value_json(a.0, a.1, default?))
  }
  jobj([
    ("name", Json(f.name)),
    ("description", reason_json(f.description)),
    ("args", Json(args)),
    ("type", self.type_ref_json(f.typ)),
    ("isDeprecated", Json(f.deprecation_reason is Some(_))),
    ("deprecationReason", reason_json(f.deprecation_reason)),
  ])
}

///|
/// A `deprecationReason` value: the reason string, or JSON null when not set.
fn reason_json(reason : String?) -> Json {
  match reason {
    Some(r) => Json(r)
    None => Json::null()
  }
}

///|
/// Filter a materialised `__Field` / `__EnumValue` list for a `fields` /
/// `enumValues` selection: unless `include` is set, drop entries carrying
/// `isDeprecated: true` (graphql-js `includeDeprecated` behaviour).
fn filter_deprecated(items : Json, included : Bool) -> Json {
  if included {
    return items
  }
  match items {
    Array(arr) => {
      let out : Array[Json] = []
      for it in arr {
        let deprecated = match it {
          Object(m) => m.get("isDeprecated") is Some(True)
          _ => false
        }
        if !deprecated {
          out.push(it)
        }
      }
      Json(out)
    }
    _ => items
  }
}
