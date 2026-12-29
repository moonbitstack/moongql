///|
/// Record a field error at `path`, pointed at the field in the document that
/// produced it.
fn Exec::add_error(
  self : Exec,
  message : String,
  path : Array[Json],
  pos : @lang.Pos,
) -> Unit {
  self.errors.push({ message, path, locations: [pos], extensions: Map([]), })
}

///|
/// Record a field error at `path` carrying a resolver-supplied `extensions` map
/// (← GraphQL spec §7.1.2).
fn Exec::add_error_ext(
  self : Exec,
  message : String,
  path : Array[Json],
  pos : @lang.Pos,
  extensions : Map[String, Json],
) -> Unit {
  self.errors.push({ message, path, locations: [pos], extensions, })
}

///|
/// Record a `FieldError` at `path`, which is how a resolver's refusal and a
/// refused permission both reach the response.
fn Exec::add_field_error(
  self : Exec,
  e : FieldError,
  path : Array[Json],
  pos : @lang.Pos,
) -> Unit {
  match e {
    FieldError(m) => self.add_error(m, path, pos)
    FieldErrorExt(m, ext) => self.add_error_ext(m, path, pos, ext)
  }
}

///|
/// Whether `name` denotes a leaf type (a scalar or an enum) rather than a
/// composite type whose fields are selected into.
fn Exec::is_leaf_type(self : Exec, name : String) -> Bool {
  @schema.is_builtin_scalar(name) ||
  self.schema.enum_by_name(name) is Some(_) ||
  self.schema.scalar_by_name(name) is Some(_) ||
  name == "__TypeKind" ||
  name == "__DirectiveLocation"
}

///|
/// Coerce a GraphQL AST value to JSON, substituting variables from the request.
fn Exec::value_to_json(self : Exec, v : @lang.Value) -> Json {
  match v {
    Variable(n) =>
      match self.variables.get(n) {
        Some(x) => x
        None => Json::null()
      }
    IntValue(s) => parse_number_json(s)
    FloatValue(s) => parse_number_json(s)
    StringValue(s, _) => Json(s)
    BooleanValue(b) => Json(b)
    NullValue => Json::null()
    EnumValue(n) => Json(n)
    ListValue(items) => {
      let out : Array[Json] = []
      for it in items {
        out.push(self.value_to_json(it))
      }
      Json(out)
    }
    ObjectValue(fields) => {
      let m : Map[String, Json] = Map([])
      for kv in fields {
        m[kv.0] = self.value_to_json(kv.1)
      }
      Json(m)
    }
  }
}

///|
/// Fill in a field's declared argument defaults for any argument the query left
/// out. An argument the query supplied — including an explicit `null` — keeps its
/// value; only a genuinely absent argument takes its default.
fn apply_arg_defaults(args : Map[String, Json], fdef : @schema.Field) -> Unit {
  for name, default in fdef.arg_defaults {
    if args.get(name) is None {
      args[name] = default
    }
  }
}

///|
/// Coerce a field's argument list to a `name -> JSON` map.
fn Exec::coerce_args(
  self : Exec,
  field : @lang.QueryField,
) -> Map[String, Json] {
  let m : Map[String, Json] = Map([])
  for a in field.arguments {
    m[a.name] = self.value_to_json(a.value)
  }
  m
}

///|
/// Run a custom scalar's `parse_value` hook over an input value, descending
/// through non-null and list wrappers so `[DateTime!]` parses element-wise. A
/// value at a built-in scalar or non-scalar position is returned unchanged.
fn Exec::coerce_input(self : Exec, value : Json, typ : @schema.GqlType) -> Json {
  match typ {
    NonNull(inner) => self.coerce_input(value, inner)
    ListOf(inner) =>
      match value {
        Array(items) => {
          let out : Array[Json] = []
          for it in items {
            out.push(self.coerce_input(it, inner))
          }
          Json(out)
        }
        _ => value
      }
    Scalar(n) | Named(n) =>
      match self.schema.scalar_by_name(n) {
        Some(sc) => if value is Null { value } else { (sc.parse_value)(value) }
        None =>
          // An input object's own fields may name a default, which a caller who
          // left the field out gets (§3.10 Input Object Field Default Values).
          match (self.schema.type_by_name(n), value) {
            (Some(t), Object(given)) if t.kind is @schema.Input => {
              for f in t.fields {
                if given.get(f.name) is None && f.default_value is Some(d) {
                  given[f.name] = d
                }
              }
              Json(given)
            }
            _ => value
          }
      }
  }
}

///|
/// Apply custom-scalar input coercion to each declared argument of `fdef` that
/// carries a value, so a resolver reading `info.arg(..)` sees parsed input.
fn Exec::apply_input_scalars(
  self : Exec,
  args : Map[String, Json],
  fdef : @schema.Field,
) -> Unit {
  for da in fdef.args {
    match args.get(da.0) {
      Some(v) => args[da.0] = self.coerce_input(v, da.1)
      None => ()
    }
  }
}

///|
/// Evaluate the `if:` argument of a `@skip`/`@include` directive (default false).
fn Exec::directive_if(self : Exec, d : @lang.Directive) -> Bool {
  for a in d.arguments {
    if a.name == "if" {
      return match json_bool(self.value_to_json(a.value)) {
        Some(b) => b
        None => false
      }
    }
  }
  false
}

///|
/// Apply `@skip(if:)` / `@include(if:)` to decide whether a selection is kept.
fn Exec::should_include(
  self : Exec,
  directives : Array[@lang.Directive],
) -> Bool {
  let mut keep = true
  for d in directives {
    if d.name == "skip" && self.directive_if(d) {
      keep = false
    } else if d.name == "include" && !self.directive_if(d) {
      keep = false
    }
  }
  keep
}

///|
/// Whether a fragment's type condition `cond` applies to an object of type
/// `obj`: the condition names the object itself or an interface it implements.
fn Exec::fragment_applies(
  self : Exec,
  cond : String,
  obj : @schema.ObjectType,
) -> Bool {
  if cond == obj.name {
    return true
  }
  for iface in obj.interfaces {
    if iface == cond {
      return true
    }
  }
  if self.schema.union_by_name(cond) is Some(u) {
    for m in u.members {
      if m == obj.name {
        return true
      }
    }
  }
  false
}

///|
/// CollectFields (GraphQL spec §6.3.2): flatten a selection set into ordered
/// response keys, expanding fragment spreads and inline fragments and honouring
/// `@skip`/`@include`. Fields sharing a response key are grouped so their
/// sub-selections merge.
fn Exec::collect_fields(
  self : Exec,
  obj : @schema.ObjectType,
  selections : Array[@lang.Selection],
  visited : Map[String, Bool],
  keys : Array[String],
  groups : Map[String, Array[@lang.QueryField]],
) -> Unit {
  for sel in selections {
    match sel {
      FieldSel(f) => {
        if !self.should_include(f.directives) {
          continue
        }
        let key = match f.alias_ {
          Some(a) => a
          None => f.name
        }
        match groups.get(key) {
          Some(g) => g.push(f)
          None => {
            keys.push(key)
            groups[key] = [f]
          }
        }
      }
      FragmentSpreadSel(name, dirs, _) => {
        if !self.should_include(dirs) {
          continue
        }
        if visited.get(name) is Some(true) {
          continue
        }
        visited[name] = true
        match self.fragments.get(name) {
          Some(frag) =>
            if self.fragment_applies(frag.type_condition, obj) {
              self.collect_fields(
                obj,
                frag.selection_set,
                visited,
                keys,
                groups,
              )
            }
          None => ()
        }
      }
      InlineFragmentSel(cond, dirs, sels, _) => {
        if !self.should_include(dirs) {
          continue
        }
        let applies = match cond {
          None => true
          Some(c) => self.fragment_applies(c, obj)
        }
        if applies {
          self.collect_fields(obj, sels, visited, keys, groups)
        }
      }
    }
  }
}
