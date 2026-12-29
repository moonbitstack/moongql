///|
/// Validate the arguments of a field against its declared argument list: every
/// supplied argument must be declared, every non-null argument must be supplied,
/// and every argument value's variables must be defined.
fn Validator::check_field_args(
  self : Validator,
  field : @lang.QueryField,
  fdef : @schema.Field,
  defined : Array[@lang.VariableDefinition]?,
) -> Unit {
  self.check_arg_uniqueness(field.arguments, field.name)
  let declared : Array[String] = []
  for a in fdef.args {
    declared.push(a.0)
  }
  for a in field.arguments {
    if !str_in(declared, a.name) {
      self.err_at(
        "Unknown argument '" + a.name + "' on field '" + field.name + "'",
        a.pos,
      )
    } else {
      for da in fdef.args {
        if da.0 == a.name {
          self.check_value_type(
            a.value,
            da.1,
            "argument '" + a.name + "' of field '" + field.name + "'",
            a.pos,
          )
          self.check_var_usage(
            a.value,
            da.1,
            fdef.arg_defaults.get(a.name) is Some(_),
            defined,
            a.pos,
          )
        }
      }
    }
    self.check_value_vars(a.value, defined, a.pos)
  }
  for da in fdef.args {
    if da.1 is NonNull(_) && fdef.arg_defaults.get(da.0) is None {
      let mut supplied = false
      for a in field.arguments {
        if a.name == da.0 {
          supplied = true
        }
      }
      if !supplied {
        self.err_at(
          "Field '" +
          field.name +
          "' is missing required argument '" +
          da.0 +
          "'",
          field.pos,
        )
      }
    }
  }
}

///|
/// A human-readable name for the kind of a literal input value, used in
/// §5.6.1 type-mismatch messages ("... found a string.").
fn value_desc(v : @lang.Value) -> String {
  match v {
    Variable(n) => "$" + n
    IntValue(_) => "an integer"
    FloatValue(_) => "a float"
    StringValue(_, _) => "a string"
    BooleanValue(_) => "a boolean"
    NullValue => "null"
    EnumValue(e) => "enum value " + e
    ListValue(_) => "a list"
    ObjectValue(_) => "an object"
  }
}

///|
/// Reproject a query-grammar `TypeRef` onto the schema builder's `GqlType` so a
/// variable's default value can flow through the same §5.6.1 checker as a
/// field-argument literal. `NamedType` becomes `Named` (the `Scalar` sugar only
/// exists on the builder side, and the value checker treats both identically).
fn typeref_to_gql(t : @lang.TypeRef) -> @schema.GqlType {
  match t {
    NamedType(n) => Named(n)
    ListType(inner) => ListOf(typeref_to_gql(inner))
    NonNullType(inner) => NonNull(typeref_to_gql(inner))
  }
}

///|
/// AreTypesCompatible (spec §5.8.5): whether a value of `vt` may stand where `lt`
/// is expected. A non-null location demands a non-null variable; a list location
/// demands a list variable, item by item; named types must be the same type, with
/// no scalar coercion (an `Int!` variable does not fit an `ID!` argument).
fn types_compatible(vt : @schema.GqlType, lt : @schema.GqlType) -> Bool {
  match (vt, lt) {
    (NonNull(vi), NonNull(li)) => types_compatible(vi, li)
    (_, NonNull(_)) => false
    (NonNull(vi), _) => types_compatible(vi, lt)
    (ListOf(vi), ListOf(li)) => types_compatible(vi, li)
    (ListOf(_), _) | (_, ListOf(_)) => false
    _ => vt.named_base() == lt.named_base()
  }
}

///|
/// AllVariableUsagesAreAllowed (spec §5.8.5): a variable may only appear where its
/// declared type fits the input position. A nullable variable still fits a non-null
/// position when something supplies the missing value — a non-null variable default
/// or a default on the location itself — so `$s` below is allowed only in the
/// second query:
///
/// ```graphql
/// query ($s: ID)       { user(id: $s) { name } }   # id: ID! — rejected
/// query ($s: ID = "1") { user(id: $s) { name } }   # the default fills the gap
/// ```
///
/// `v` may be a literal wrapping the variable, so list entries and input-object
/// fields are followed to the position the variable actually occupies. Nothing
/// happens for a fragment body (`defined` is `None`) or for a variable the
/// operation never declared, which §5.8.3 reports instead.
fn Validator::check_var_usage(
  self : Validator,
  v : @lang.Value,
  loc : @schema.GqlType,
  loc_default : Bool,
  defined : Array[@lang.VariableDefinition]?,
  pos : @lang.Pos,
) -> Unit {
  let vds = match defined {
    Some(x) => x
    None => return
  }
  match v {
    Variable(n) =>
      match var_def(vds, n) {
        None => ()
        Some(vd) => {
          let vt = typeref_to_gql(vd.typ)
          let ok = match loc {
            NonNull(inner) if !(vt is NonNull(_)) =>
              (
                loc_default ||
                (match vd.default_value {
                  None | Some(NullValue) => false
                  Some(_) => true
                })
              ) &&
              types_compatible(vt, inner)
            _ => types_compatible(vt, loc)
          }
          if !ok {
            self.err_at(
              "Variable '$" +
              vd.variable +
              "' of type '" +
              vd.typ.to_query() +
              "' used in position expecting type '" +
              @schema.type_sdl(loc) +
              "'.",
              pos,
            )
          }
        }
      }
    ListValue(items) => {
      let item = match loc {
        NonNull(ListOf(i)) | ListOf(i) => i
        _ => loc
      }
      for it in items {
        self.check_var_usage(it, item, false, defined, pos)
      }
    }
    ObjectValue(fields) =>
      match self.schema.type_by_name(loc.named_base()) {
        Some(td) =>
          for kv in fields {
            match td.field_by_name(kv.0) {
              Some(fd) =>
                self.check_var_usage(kv.1, fd.typ, false, defined, pos)
              None => ()
            }
          }
        None => ()
      }
    _ => ()
  }
}

///|
/// Values of Correct Type (spec §5.6.1): a literal input value must be coercible
/// to its expected type. Variables are skipped here (their compatibility is a
/// separate rule); `null` is accepted at any nullable position but rejected under
/// a non-null wrapper. List positions accept either a list literal (each element
/// checked against the item type) or a single value (list input coercion).
fn Validator::check_value_type(
  self : Validator,
  v : @lang.Value,
  t : @schema.GqlType,
  ctx : String,
  pos : @lang.Pos,
) -> Unit {
  if v is Variable(_) {
    return
  }
  match t {
    NonNull(inner) =>
      if v is NullValue {
        self.err_at(
          ctx +
          " of non-null type '" +
          @schema.type_sdl(t) +
          "' must not be null.",
          pos,
        )
      } else {
        self.check_value_type(v, inner, ctx, pos)
      }
    ListOf(inner) =>
      match v {
        NullValue => ()
        ListValue(items) =>
          for it in items {
            self.check_value_type(it, inner, ctx, pos)
          }
        _ => self.check_value_type(v, inner, ctx, pos)
      }
    Scalar(name) | Named(name) =>
      if !(v is NullValue) {
        self.check_named_value(v, name, ctx, pos)
      }
  }
}
