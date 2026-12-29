///|
/// The response keys named under a field's selection, in document order, with
/// fragments expanded and type conditions not yet applied. A resolver that
/// builds its query from the request reads it; a resolver that ignores it still
/// runs, so the list is a hint about the document, not a promise about types.
fn Exec::selection_keys(
  self : Exec,
  fields : Array[@lang.QueryField],
) -> Array[String] {
  let out : Array[String] = []
  let seen : Map[String, Bool] = Map([])
  let visited : Map[String, Bool] = Map([])
  for f in fields {
    self.selection_keys_of(f.selection_set, visited, seen, out)
  }
  out
}

///|
/// One pass of `selection_keys` over a selection set.
fn Exec::selection_keys_of(
  self : Exec,
  sels : Array[@lang.Selection],
  visited : Map[String, Bool],
  seen : Map[String, Bool],
  out : Array[String],
) -> Unit {
  for sel in sels {
    match sel {
      FieldSel(f) => {
        let key = match f.alias_ {
          Some(a) => a
          None => f.name
        }
        if seen.get(key) is None {
          seen[key] = true
          out.push(key)
        }
      }
      FragmentSpreadSel(name, _, _) =>
        if visited.get(name) is None {
          visited[name] = true
          match self.fragments.get(name) {
            Some(frag) =>
              self.selection_keys_of(frag.selection_set, visited, seen, out)
            None => ()
          }
        }
      InlineFragmentSel(_, _, sels, _) =>
        self.selection_keys_of(sels, visited, seen, out)
    }
  }
}

///|
/// The information a resolver receives for `field` on `parent`: the coerced
/// arguments (defaults filled in, custom scalars parsed) and the keys the
/// document selects beneath it.
fn Exec::info_for(
  self : Exec,
  obj : @schema.ObjectType,
  field : @lang.QueryField,
  parent : Json,
  fields : Array[@lang.QueryField],
) -> ResolveInfo {
  let name = field.name
  let args = self.coerce_args(field)
  match obj.field_by_name(name) {
    Some(fdef) => {
      apply_arg_defaults(args, fdef)
      self.apply_input_scalars(args, fdef)
    }
    None => ()
  }
  {
    parent,
    args,
    ctx: self.ctx,
    field_name: name,
    selection: self.selection_keys(fields),
    di_scope: None,
  }
}

///|
/// The refusal this field's permission or an extension makes, or `None` when the
/// field may be resolved. Permissions are asked of the field's own path, so a
/// refused field is a field error there and the rest of the response stands.
fn Exec::pre_field(
  self : Exec,
  key : String,
  info : ResolveInfo,
) -> FieldError? {
  match self.resolvers.permissions.get(key) {
    Some(allowed) => if !allowed(info) { return Some(not_permitted()) }
    None => ()
  }
  for ext in self.resolvers.extensions {
    ext.on_field(info) catch {
      e => return Some(field_error(e))
    }
  }
  None
}

///|
/// The value an extension replaces a completed field value with, in registration
/// order.
fn Exec::post_field(self : Exec, info : ResolveInfo, value : Json) -> Json {
  let mut out = value
  for ext in self.resolvers.extensions {
    out = ext.on_result(info, out)
  }
  out
}

///|
/// The declared type of `field_name` on `obj`, resolving the introspection
/// meta-fields (`__typename`, and `__schema`/`__type` on the query root).
fn Exec::field_type_of(
  self : Exec,
  obj : @schema.ObjectType,
  field_name : String,
) -> @schema.GqlType? {
  if field_name == "__typename" {
    return Some(NonNull(@schema.Scalar("String")))
  }
  if obj.name == self.schema.query {
    if field_name == "__schema" {
      return Some(NonNull(@schema.Named("__Schema")))
    }
    if field_name == "__type" {
      return Some(Named("__Type"))
    }
  }
  match obj.field_by_name(field_name) {
    Some(f) => Some(f.typ)
    None => None
  }
}

///|
/// The value of a field that has no registered resolver: the introspection roots
/// on the query type, otherwise the field read off the parent object by name —
/// `default_field_resolver`, which is what lets a plain JSON object stand in for
/// a typed one.
fn Exec::default_raw(
  self : Exec,
  obj : @schema.ObjectType,
  field : @lang.QueryField,
  info : ResolveInfo,
) -> Json {
  let name = field.name
  if obj.name == self.schema.query {
    if name == "__schema" {
      return self.introspection_schema()
    }
    if name == "__type" {
      let tn = match info.args.get("name") {
        Some(String(s)) => s
        _ => ""
      }
      return self.introspection_type_by_name(tn)
    }
  }
  let raw = match info.parent {
    Object(m) =>
      match m.get(name) {
        Some(v) => v
        None => Json::null()
      }
    _ => Json::null()
  }
  if obj.name == "__Type" && (name == "fields" || name == "enumValues") {
    return filter_deprecated(
      raw,
      info.args.get("includeDeprecated") is Some(True),
    )
  }
  raw
}

///|
/// Resolve a field's raw JSON value: dispatch to its registered resolver, the
/// introspection roots, or the default resolver (read the field off the parent).
/// A `FieldError` becomes a recorded field error and a null value.
fn Exec::resolve_raw(
  self : Exec,
  obj : @schema.ObjectType,
  field : @lang.QueryField,
  info : ResolveInfo,
  path : Array[Json],
) -> Json {
  let name = field.name
  if name == "__typename" {
    return Json(obj.name)
  }
  let key = obj.name + "." + name
  match self.pre_field(key, info) {
    Some(e) => {
      self.add_field_error(e, path, field.pos)
      return Json::null()
    }
    None => ()
  }
  match self.resolvers.map.get(key) {
    Some(resolver) =>
      resolver(info) catch {
        FieldError(m) => {
          self.add_error(m, path, field.pos)
          Json::null()
        }
        FieldErrorExt(m, ext) => {
          self.add_error_ext(m, path, field.pos, ext)
          Json::null()
        }
      }
    None => self.default_raw(obj, field, info)
  }
}

///|
/// Look up an output object type by name, spanning the user schema and the
/// synthetic introspection types (`__Schema`, `__Type`, ...).
fn Exec::output_type(self : Exec, name : String) -> @schema.ObjectType? {
  match self.schema.type_by_name(name) {
    Some(t) => Some(t)
    None => @schema.introspection_type_def(name)
  }
}

///|
/// Execute one field group: resolve it, then complete it against its type,
/// absorbing a `NullBubble` into a null field value when the field is nullable
/// or re-raising it to null the parent when the field is non-null.
fn Exec::execute_field(
  self : Exec,
  obj : @schema.ObjectType,
  fields : Array[@lang.QueryField],
  parent : Json,
  path : Array[Json],
) -> Json raise NullBubble {
  let first = fields[0]
  match self.field_type_of(obj, first.name) {
    None => {
      self.add_error(
        "Cannot query field '" + first.name + "' on type '" + obj.name + "'",
        path,
        first.pos,
      )
      Json::null()
    }
    Some(ftype) => {
      let recorded = self.errors.length()
      let info = self.info_for(obj, first, parent, fields)
      let raw = self.resolve_raw(obj, first, info, path)
      // A resolver that raised has its error recorded already; the null it
      // leaves behind propagates without a second one, as in graphql-js.
      if raw is Null && ftype is NonNull(_) && self.errors.length() > recorded {
        raise NullBubble
      }
      let value = self.complete(ftype, raw, fields, path) catch {
        NullBubble =>
          if ftype is NonNull(_) {
            raise NullBubble
          } else {
            Json::null()
          }
      }
      let post = self.apply_exec_directives(
        first.directives,
        self.post_field(info, value),
      )
      let (final_val, failed) = self.apply_directive_handlers(
        first.directives,
        info,
        path,
        post,
      )
      if failed && ftype is NonNull(_) {
        raise NullBubble
      }
      final_val
    }
  }
}

///|
/// Apply any user-registered executable directives on `directives` to a field's
/// completed `value`, in order: each directive whose definition carries an
/// `on_field` hook transforms the value, threading the coerced directive
/// arguments. `@skip` / `@include` are not seen here — they were already resolved
/// during field collection — so only value-altering custom directives take effect.
fn Exec::apply_exec_directives(
  self : Exec,
  directives : Array[@lang.Directive],
  value : Json,
) -> Json {
  let mut out = value
  for d in directives {
    match self.schema.directive_def_by_name(d.name) {
      Some(def) =>
        match def.on_field {
          Some(hook) => {
            let args : Map[String, Json] = Map([])
            for a in d.arguments {
              args[a.name] = self.value_to_json(a.value)
            }
            out = hook(out, args)
          }
          None => ()
        }
      None => ()
    }
  }
  out
}
