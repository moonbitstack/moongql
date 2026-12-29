///|
/// Check a non-null literal against a named leaf/input type: the five built-in
/// scalars by JSON shape, enums by membership, input objects field-by-field.
/// Custom scalars and output types accept anything (their coercion is user code).
fn Validator::check_named_value(
  self : Validator,
  v : @lang.Value,
  name : String,
  ctx : String,
  pos : @lang.Pos,
) -> Unit {
  match name {
    "Int" =>
      if !(v is IntValue(_)) {
        self.err_at(
          ctx + " expected type 'Int', found " + value_desc(v) + ".",
          pos,
        )
      }
    "Float" =>
      match v {
        IntValue(_) | FloatValue(_) => ()
        _ =>
          self.err_at(
            ctx + " expected type 'Float', found " + value_desc(v) + ".",
            pos,
          )
      }
    "String" =>
      if !(v is StringValue(_, _)) {
        self.err_at(
          ctx + " expected type 'String', found " + value_desc(v) + ".",
          pos,
        )
      }
    "Boolean" =>
      if !(v is BooleanValue(_)) {
        self.err_at(
          ctx + " expected type 'Boolean', found " + value_desc(v) + ".",
          pos,
        )
      }
    "ID" =>
      match v {
        StringValue(_, _) | IntValue(_) => ()
        _ =>
          self.err_at(
            ctx + " expected type 'ID', found " + value_desc(v) + ".",
            pos,
          )
      }
    _ =>
      match self.schema.enum_by_name(name) {
        Some(en) =>
          match v {
            EnumValue(ev) =>
              if !str_in(en.values, ev) {
                self.err_at(
                  ctx +
                  ": value '" +
                  ev +
                  "' does not exist in enum '" +
                  name +
                  "'.",
                  pos,
                )
              }
            _ =>
              self.err_at(
                ctx +
                " expected enum '" +
                name +
                "', found " +
                value_desc(v) +
                ".",
                pos,
              )
          }
        None =>
          match self.schema.type_by_name(name) {
            Some(td) =>
              if td.kind == Input {
                self.check_input_value(v, td, ctx, pos)
              }
            None => ()
          }
      }
  }
}

///|
/// Check a literal against an input object type: it must be an object literal,
/// every provided field must be declared, each field's value must match the
/// field type, and every non-null field must be supplied.
fn Validator::check_input_value(
  self : Validator,
  v : @lang.Value,
  td : @schema.ObjectType,
  ctx : String,
  pos : @lang.Pos,
) -> Unit {
  match v {
    ObjectValue(fields) => {
      let seen : Array[String] = []
      for kv in fields {
        let (fname, fval) = kv
        if seen.contains(fname) {
          self.err_at(
            "There can be only one input field named '" +
            td.name +
            "." +
            fname +
            "'.",
            pos,
          )
        }
        seen.push(fname)
        match td.field_by_name(fname) {
          Some(fdef) =>
            self.check_value_type(
              fval,
              fdef.typ,
              "field '" + td.name + "." + fname + "'",
              pos,
            )
          None =>
            self.err_at(
              "Field '" +
              fname +
              "' is not defined by input type '" +
              td.name +
              "'.",
              pos,
            )
        }
      }
      for fdef in td.fields {
        if fdef.typ is NonNull(_) {
          let mut present = false
          for kv in fields {
            if kv.0 == fdef.name {
              present = true
            }
          }
          if !present {
            self.err_at(
              "Field '" +
              td.name +
              "." +
              fdef.name +
              "' of required type '" +
              @schema.type_sdl(fdef.typ) +
              "' was not provided.",
              pos,
            )
          }
        }
      }
    }
    _ =>
      self.err_at(
        ctx +
        " expected input object '" +
        td.name +
        "', found " +
        value_desc(v) +
        ".",
        pos,
      )
  }
}

///|
/// Validate a selection set against the object type named `type_name`. `pos` is
/// where that type was named — the operation, field or fragment the set hangs
/// off — and is what an error about the set as a whole points at.
fn Validator::check_selection_set(
  self : Validator,
  type_name : String,
  selections : Array[@lang.Selection],
  defined : Array[@lang.VariableDefinition]?,
  pos : @lang.Pos,
) -> Unit {
  match self.schema.union_by_name(type_name) {
    Some(u) => {
      self.check_union_selection_set(type_name, u, selections, defined)
      return
    }
    None => ()
  }
  self.check_can_merge(type_name, selections)
  let obj = match self.lookup_type(type_name) {
    Some(o) => o
    None => {
      self.err_at("Cannot select on unknown type '" + type_name + "'", pos)
      return
    }
  }
  for sel in selections {
    match sel {
      FieldSel(f) => {
        self.check_directives(f.directives, defined, "FIELD")
        if f.name == "__typename" {
          if f.selection_set.length() > 0 {
            self.err_at(
              "Field '__typename' must not have a selection set",
              f.pos,
            )
          }
          continue
        }
        if type_name == self.schema.query &&
          (f.name == "__schema" || f.name == "__type") {
          let meta = if f.name == "__schema" { "__Schema" } else { "__Type" }
          for a in f.arguments {
            self.check_value_vars(a.value, defined, a.pos)
          }
          if f.selection_set.length() == 0 {
            self.err_at(
              "Field '" + f.name + "' must have a selection of subfields",
              f.pos,
            )
          } else {
            self.check_selection_set(meta, f.selection_set, defined, f.pos)
          }
          continue
        }
        match obj.field_by_name(f.name) {
          None =>
            self.err_at(
              "Cannot query field '" + f.name + "' on type '" + type_name + "'",
              f.pos,
            )
          Some(fdef) => {
            self.check_field_args(f, fdef, defined)
            let base = fdef.typ.named_base()
            if self.is_leaf(base) {
              if f.selection_set.length() > 0 {
                self.err_at(
                  "Field '" +
                  f.name +
                  "' of leaf type '" +
                  base +
                  "' must not have a selection set",
                  f.pos,
                )
              }
            } else if self.schema.union_by_name(base) is Some(u) {
              if f.selection_set.length() == 0 {
                self.err_at(
                  "Field '" +
                  f.name +
                  "' of union type '" +
                  base +
                  "' must have a selection of subfields",
                  f.pos,
                )
              } else {
                self.check_union_selection_set(
                  base,
                  u,
                  f.selection_set,
                  defined,
                )
              }
            } else if self.lookup_type(base) is Some(_) {
              if f.selection_set.length() == 0 {
                self.err_at(
                  "Field '" +
                  f.name +
                  "' of type '" +
                  base +
                  "' must have a selection of subfields",
                  f.pos,
                )
              } else {
                self.check_selection_set(base, f.selection_set, defined, f.pos)
              }
            } else {
              self.err_at(
                "Field '" + f.name + "' has unknown type '" + base + "'",
                f.pos,
              )
            }
          }
        }
      }
      FragmentSpreadSel(name, dirs, spos) => {
        self.check_directives(dirs, defined, "FRAGMENT_SPREAD")
        match self.fragments.get(name) {
          Some(frag) =>
            if !self.types_overlap(type_name, frag.type_condition) {
              self.err_at(
                "Fragment '" +
                name +
                "' cannot be spread here as objects of type '" +
                type_name +
                "' can never be of type '" +
                frag.type_condition +
                "'",
                spos,
              )
            }
          None => self.err_at("Unknown fragment '" + name + "'", spos)
        }
      }
      InlineFragmentSel(cond, dirs, sels, fpos) => {
        self.check_directives(dirs, defined, "INLINE_FRAGMENT")
        let cond_type = match cond {
          Some(c) => c
          None => type_name
        }
        if self.type_exists(cond_type) {
          if !self.types_overlap(type_name, cond_type) {
            self.err_at(
              "Fragment cannot be spread here as objects of type '" +
              type_name +
              "' can never be of type '" +
              cond_type +
              "'",
              fpos,
            )
          }
          self.check_selection_set(cond_type, sels, defined, fpos)
        } else {
          self.err_at(
            "Inline fragment on unknown type '" + cond_type + "'",
            fpos,
          )
        }
      }
    }
  }
}
