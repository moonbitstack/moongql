///|
/// Validate a selection set at a union position: only `__typename` and fragments
/// on member types (or the union itself) may select into a union. A direct field
/// selection other than `__typename` is an error.
fn Validator::check_union_selection_set(
  self : Validator,
  union_name : String,
  u : @schema.UnionType,
  selections : Array[@lang.Selection],
  defined : Array[@lang.VariableDefinition]?,
) -> Unit {
  self.check_can_merge(union_name, selections)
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
        } else {
          self.err_at(
            "Cannot query field '" +
            f.name +
            "' directly on union type '" +
            union_name +
            "'; select it inside an inline fragment on a member type",
            f.pos,
          )
        }
      }
      FragmentSpreadSel(name, dirs, spos) => {
        self.check_directives(dirs, defined, "FRAGMENT_SPREAD")
        if !self.fragments.contains(name) {
          self.err_at("Unknown fragment '" + name + "'", spos)
        }
      }
      InlineFragmentSel(cond, dirs, sels, fpos) => {
        self.check_directives(dirs, defined, "INLINE_FRAGMENT")
        let cond_type = match cond {
          Some(c) => c
          None => union_name
        }
        if cond_type == union_name {
          self.check_union_selection_set(union_name, u, sels, defined)
        } else if str_in(u.members, cond_type) {
          self.check_selection_set(cond_type, sels, defined, fpos)
        } else {
          self.err_at(
            "Inline fragment type '" +
            cond_type +
            "' is not a member of union '" +
            union_name +
            "'",
            fpos,
          )
        }
      }
    }
  }
}

///|
/// The concrete object types a value of `name` could be at runtime (← the spec's
/// possible types): a union's members, an interface's implementers, or the type
/// itself for an object or leaf.
fn Validator::possible_types(self : Validator, name : String) -> Array[String] {
  match self.schema.union_by_name(name) {
    Some(u) => u.members
    None => {
      let impls : Array[String] = []
      for t in self.schema.types {
        if t.kind is Object {
          for i in t.interfaces {
            if i == name {
              impls.push(t.name)
              break
            }
          }
        }
      }
      if impls.is_empty() {
        [name]
      } else {
        impls
      }
    }
  }
}

///|
/// Whether a fragment on `frag_type` can ever apply within a selection on
/// `parent` (← the spec's `DoTypesOverlap`, §5.5.2.3): their possible concrete
/// types must intersect.
fn Validator::types_overlap(
  self : Validator,
  parent : String,
  frag_type : String,
) -> Bool {
  if parent == frag_type {
    return true
  }
  let pb = self.possible_types(frag_type)
  for x in self.possible_types(parent) {
    if pb.contains(x) {
      return true
    }
  }
  false
}

///|
/// Whether a name denotes a selectable type: a composite/introspection type or a
/// union. Used to accept union type conditions on fragments.
fn Validator::type_exists(self : Validator, name : String) -> Bool {
  // An input object is a type, but not a *composite* one: nothing selects fields
  // from it, so a fragment cannot condition on it (§5.5.1.3).
  match self.lookup_type(name) {
    Some(t) => !(t.kind is Input)
    None => self.schema.union_by_name(name) is Some(_)
  }
}

///|
/// Validate a single operation: its root type must be configured, its variable
/// definitions must name existing input types, and its selection set must be
/// valid.
fn Validator::check_operation(
  self : Validator,
  op : @lang.OperationDefinition,
) -> Unit {
  let root = match op.operation {
    Query => Some(self.schema.query)
    Mutation => self.schema.mutation
    Subscription => self.schema.subscription
  }
  let root_type = match root {
    Some(r) => r
    None => {
      self.err_at("Schema has no root type for this operation", op.pos)
      return
    }
  }
  let op_location = match op.operation {
    Query => "QUERY"
    Mutation => "MUTATION"
    Subscription => "SUBSCRIPTION"
  }
  self.check_directives(op.directives, None, op_location)
  let defined : Array[@lang.VariableDefinition] = []
  for vd in op.variable_definitions {
    // §5.8.1 Variable Uniqueness: a variable name is defined at most once.
    if var_def(defined, vd.variable) is Some(_) {
      self.err_at("Duplicate variable '$" + vd.variable + "'", vd.pos)
    }
    defined.push(vd)
    self.check_directives(vd.directives, Some(defined), "VARIABLE_DEFINITION")
    let base = typeref_base(vd.typ)
    // §5.8.2 Variables Are Input Types: a variable's type must be a scalar, enum,
    // or input object — never an output object, interface, or union.
    let is_input_type = @schema.is_builtin_scalar(base) ||
      self.schema.enum_by_name(base) is Some(_) ||
      self.schema.scalar_by_name(base) is Some(_) ||
      (self.schema.type_by_name(base) is Some(t) && t.kind is Input)
    if !is_input_type {
      let exists = self.schema.type_by_name(base) is Some(_) ||
        self.schema.union_by_name(base) is Some(_)
      if exists {
        self.err_at(
          "Variable '$" +
          vd.variable +
          "' cannot be non-input type '" +
          base +
          "'",
          vd.pos,
        )
      } else {
        self.err_at(
          "Variable '$" + vd.variable + "' has unknown type '" + base + "'",
          vd.pos,
        )
      }
    }
    // §5.6.1 also governs a variable's default value, a constant literal.
    match vd.default_value {
      Some(dv) =>
        self.check_value_type(
          dv,
          typeref_to_gql(vd.typ),
          "variable '$" + vd.variable + "'",
          vd.pos,
        )
      None => ()
    }
  }
  if op.operation is Subscription {
    self.check_single_root_field(op)
  }
  self.check_selection_set(root_type, op.selection_set, Some(defined), op.pos)
  self.check_spread_var_usages(root_type, op.selection_set, defined, false, [])
  // §5.8.4 All Variables Used: every defined variable is referenced somewhere in
  // the operation (directly or through a spread fragment).
  let used : Array[(String, @lang.Pos)] = []
  self.collect_used_variables(op.selection_set, Map([]), used)
  for vd in op.variable_definitions {
    if used.search_by(u => u.0 == vd.variable) is None {
      self.err_at("Variable '$" + vd.variable + "' is never used", vd.pos)
    }
  }
  // §5.8.3 All Variable Uses Defined, over the same transitive set. Checking only
  // the operation's own selections misses the common case — a variable referenced
  // inside a fragment the operation spreads — which then executed as null.
  for u in used {
    if var_def(defined, u.0) is None {
      self.err_at(
        "Variable '$" +
        u.0 +
        "' is not defined by operation '" +
        (match op.name {
          Some(n) => n
          None => "(anonymous)"
        }) +
        "'",
        u.1,
      )
    }
  }
}
