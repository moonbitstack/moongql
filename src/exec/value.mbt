///|
/// The object types a value at `name` (an interface or a union) can be: the
/// members of a union, or the objects declaring the interface.
fn Exec::possible_types(
  self : Exec,
  name : String,
) -> Array[@schema.ObjectType] {
  let out : Array[@schema.ObjectType] = []
  if self.schema.union_by_name(name) is Some(u) {
    for m in u.members {
      if self.schema.type_by_name(m) is Some(t) {
        out.push(t)
      }
    }
    return out
  }
  for t in self.schema.types {
    if t.kind is @schema.Object && t.interfaces.contains(name) {
      out.push(t)
    }
  }
  out
}

///|
/// The name of the object type a value at `abstract_name` is, from the hooks this
/// resolver registry supplies: an explicit `resolve_type` first, then the value's
/// own `__typename`, then each possible type's `is_type_of`. `None` when nothing
/// answered.
fn Exec::hook_typename(
  self : Exec,
  abstract_name : String,
  value : Json,
) -> String? {
  match self.resolvers.type_hooks.get(abstract_name) {
    Some(hook) =>
      match hook(value, self.ctx) {
        Some(tn) => return Some(tn)
        None => ()
      }
    None => ()
  }
  let carried = match value {
    Object(m) =>
      match m.get("__typename") {
        Some(String(tn)) => Some(tn)
        _ => None
      }
    _ => None
  }
  if carried is Some(_) {
    return carried
  }
  for t in self.possible_types(abstract_name) {
    match self.resolvers.instance_hooks.get(t.name) {
      Some(hook) => if hook(value, self.ctx) { return Some(t.name) }
      None => ()
    }
  }
  None
}

///|
/// Whether `name` is one of the object types a value at `abstract_name` may be.
fn Exec::is_possible_type(
  self : Exec,
  abstract_name : String,
  name : String,
) -> Bool {
  for t in self.possible_types(abstract_name) {
    if t.name == name {
      return true
    }
  }
  false
}

///|
/// Choose the concrete object type for a value at an interface position: the
/// hooks answer first, then the value's `__typename`; a name that is not an
/// implementation of the interface is a field error, and a value nothing
/// answered for stays at the declared type (its fields are the interface's).
fn Exec::concrete_type(
  self : Exec,
  declared : @schema.ObjectType,
  value : Json,
  path : Array[Json],
  pos : @lang.Pos,
) -> @schema.ObjectType? {
  match self.hook_typename(declared.name, value) {
    None => Some(declared)
    Some(tn) =>
      if tn == declared.name {
        Some(declared)
      } else if !self.is_possible_type(declared.name, tn) {
        self.add_error(
          "Runtime Object type '" +
          tn +
          "' is not a possible type for '" +
          declared.name +
          "'",
          path,
          pos,
        )
        None
      } else {
        self.schema.type_by_name(tn)
      }
  }
}

///|
/// Serialise a leaf value through a custom scalar's `serialize` hook, or return
/// it unchanged for a built-in scalar or enum.
fn Exec::serialize_leaf(self : Exec, name : String, value : Json) -> Json {
  match self.schema.scalar_by_name(name) {
    Some(sc) => (sc.serialize)(value)
    None => value
  }
}

///|
/// Resolve the concrete member type for a value at a union position: ask the
/// hooks, then read the value's `__typename`, and check that the name is one of
/// the union's members. A value nothing answered for, or a non-member name, is a
/// field error.
fn Exec::union_member(
  self : Exec,
  u : @schema.UnionType,
  value : Json,
  path : Array[Json],
  pos : @lang.Pos,
) -> @schema.ObjectType? {
  let tn = match self.hook_typename(u.name, value) {
    Some(name) => name
    None => ""
  }
  if tn == "" {
    self.add_error(
      "Cannot resolve concrete type for union '" +
      u.name +
      "': value has no __typename",
      path,
      pos,
    )
    return None
  }
  let mut is_member = false
  for m in u.members {
    if m == tn {
      is_member = true
    }
  }
  if !is_member {
    self.add_error(
      "Type '" + tn + "' is not a member of union '" + u.name + "'",
      path,
      pos,
    )
    return None
  }
  match self.schema.type_by_name(tn) {
    Some(t) => Some(t)
    None => {
      self.add_error("Union member type '" + tn + "' is not defined", path, pos)
      None
    }
  }
}

///|
/// The merged sub-selection sets of all fields grouped under one response key.
fn merge_subselections(
  fields : Array[@lang.QueryField],
) -> Array[@lang.Selection] {
  let out : Array[@lang.Selection] = []
  for f in fields {
    for s in f.selection_set {
      out.push(s)
    }
  }
  out
}

///|
/// CompleteValue (GraphQL spec §6.4.3): coerce a resolved value to the shape its
/// field type demands. Non-null violations raise `NullBubble`, list items are
/// completed element-wise, leaf types serialise as-is, and composite types
/// recurse into their sub-selection. Introspection types (`__Schema`, `__Type`,
/// ...) complete against pre-materialised JSON via the default resolver.
fn Exec::complete(
  self : Exec,
  ftype : @schema.GqlType,
  value : Json,
  fields : Array[@lang.QueryField],
  path : Array[Json],
) -> Json raise NullBubble {
  // Every field in a group answers under one response key, so the first one is
  // the point in the document this value belongs to.
  let pos = fields[0].pos
  match ftype {
    NonNull(inner) => {
      let r = self.complete(inner, value, fields, path)
      if r is Null {
        self.add_error("Cannot return null for non-nullable field", path, pos)
        raise NullBubble
      }
      r
    }
    ListOf(inner) =>
      match value {
        Null => Json::null()
        Array(items) => {
          let out : Array[Json] = []
          for i, item in items {
            let ipath = path.copy()
            ipath.push(Json(i))
            out.push(self.complete(inner, item, fields, ipath))
          }
          Json(out)
        }
        _ => {
          self.add_error("Expected a list value", path, pos)
          Json::null()
        }
      }
    Scalar(name) => self.serialize_leaf(name, value)
    Named(name) =>
      if self.is_leaf_type(name) {
        self.serialize_leaf(name, value)
      } else {
        match value {
          Null => Json::null()
          _ =>
            if self.schema.union_by_name(name) is Some(u) {
              match self.union_member(u, value, path, pos) {
                Some(obj) =>
                  self.execute_selection_set(
                    obj,
                    merge_subselections(fields),
                    value,
                    path,
                  )
                None => Json::null()
              }
            } else {
              match self.output_type(name) {
                Some(decl) =>
                  match self.concrete_type(decl, value, path, pos) {
                    Some(obj) =>
                      self.execute_selection_set(
                        obj,
                        merge_subselections(fields),
                        value,
                        path,
                      )
                    None => Json::null()
                  }
                None => {
                  self.add_error(
                    "Unknown output type '" + name + "'",
                    path,
                    pos,
                  )
                  Json::null()
                }
              }
            }
        }
      }
  }
}
