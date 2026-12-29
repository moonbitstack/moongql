///|
/// §3.6.1.4 and §3.6.2: each field's type is of the right side of the schema, its
/// arguments are input types, and its own name and its arguments' names are each
/// written once.
fn Checker::check_fields(self : Checker, t : ObjectType) -> Unit {
  if t.fields.is_empty() {
    self.fail(
      if t.kind is Input {
        "Input Object type \{t.name} must define one or more fields."
      } else if t.kind is Interface {
        "Interface type \{t.name} must define one or more fields."
      } else {
        "Type \{t.name} must define one or more fields."
      },
    )
  }
  let seen : Map[String, Unit] = Map([])
  for f in t.fields {
    if seen.get(f.name) is Some(_) {
      self.fail("Field '\{t.name}.\{f.name}' can only be defined once.")
    } else {
      seen[f.name] = ()
    }
    if t.kind is Input {
      if !f.args.is_empty() {
        self.fail("Input field '\{t.name}.\{f.name}' cannot have arguments.")
      }
      if !self.is_input_type(f.typ) {
        self.fail(
          "The type of \{t.name}.\{f.name} must be Input Type but got: \{rule_text(f.typ)}.",
        )
      }
    } else if !self.is_output_type(f.typ) {
      self.fail(
        "The type of \{t.name}.\{f.name} must be Output Type but got: \{rule_text(f.typ)}.",
      )
    }
    let args : Map[String, Unit] = Map([])
    for a in f.args {
      let (name, ty) = a
      if args.get(name) is Some(_) {
        self.fail(
          "Argument '\{t.name}.\{f.name}(\{name}:)' can only be defined once.",
        )
      } else {
        args[name] = ()
      }
      if !self.is_input_type(ty) {
        self.fail(
          "The type of \{t.name}.\{f.name}(\{name}:) must be Input Type but got: \{rule_text(ty)}.",
        )
      }
    }
  }
}

///|
/// §3.6.3.1: an object or interface that implements an interface carries every
/// field of it, with a type that is a sub-type and arguments that match exactly,
/// and it declares the interfaces its interfaces implement.
fn Checker::check_implementation(
  self : Checker,
  t : ObjectType,
  iface_name : String,
) -> Unit {
  let iface = match self.schema.type_by_name(iface_name) {
    Some(i) =>
      if i.kind is Interface {
        i
      } else {
        self.fail(
          "Type \{t.name} must only implement Interface types, it cannot implement \{iface_name}.",
        )
        return
      }
    None => {
      self.fail(
        "Type \{t.name} must only implement Interface types, it cannot implement \{iface_name}.",
      )
      return
    }
  }
  if t.name == iface_name {
    self.fail(
      "Type \{t.name} cannot implement itself because it would create a circular reference.",
    )
    return
  }
  for i in iface.interfaces {
    if !t.interfaces.contains(i) {
      self.fail(
        "Type \{t.name} must implement \{i} because it is implemented by \{iface_name}.",
      )
    }
  }
  for field in iface.fields {
    let own = match t.field_by_name(field.name) {
      Some(f) => f
      None => {
        self.fail(
          "Interface field \{iface_name}.\{field.name} expected but \{t.name} does not provide it.",
        )
        continue
      }
    }
    if !self.is_sub_type(own.typ, field.typ) {
      self.fail(
        "Interface field \{iface_name}.\{field.name} expects type \{rule_text(field.typ)} but \{t.name}.\{own.name} is type \{rule_text(own.typ)}.",
      )
    }
    for arg in field.args {
      let (name, ty) = arg
      match own.args.iter().find_first(a => a.0 == name) {
        None =>
          self.fail(
            "Interface field argument \{iface_name}.\{field.name}(\{name}:) expected but \{t.name}.\{own.name} does not provide it.",
          )
        Some((_, own_ty)) =>
          if !(own_ty == ty) {
            self.fail(
              "Interface field argument \{iface_name}.\{field.name}(\{name}:) expects type \{rule_text(ty)} but \{t.name}.\{own.name}(\{name}:) is type \{rule_text(own_ty)}.",
            )
          }
      }
    }
    for arg in own.args {
      let (name, ty) = arg
      if ty is NonNull(_) && !field.args.iter().any(a => a.0 == name) {
        self.fail(
          "Object field \{t.name}.\{own.name} includes required argument \{name} that is missing from the Interface field \{iface_name}.\{field.name}.",
        )
      }
    }
  }
}

///|
/// §3.6.3: every declared interface is checked against the object or interface
/// that implements it.
fn Checker::check_interfaces(self : Checker) -> Unit {
  for t in self.schema.types {
    if t.kind is Input {
      continue
    }
    for iface_name in t.interfaces {
      self.check_implementation(t, iface_name)
    }
  }
}

///|
/// §3.6.4.2: no input object reaches itself through a chain of non-null fields —
/// there would be no value that satisfies it. `path` is the chain walked so far,
/// and `seen` the objects already on it.
fn Checker::check_input_cycle(
  self : Checker,
  t : ObjectType,
  path : Array[String],
  seen : Array[String],
) -> Unit {
  if seen.contains(t.name) {
    self.fail(
      "Cannot reference Input Object '\{t.name}' within itself through a series of non-null fields: '\{path.join(".")}'.",
    )
    return
  }
  let seen = seen.copy()
  seen.push(t.name)
  for f in t.fields {
    if f.typ is NonNull(inner) {
      let base = inner.named_base()
      match self.schema.type_by_name(base) {
        Some(next) if next.kind is Input => {
          let here = path.copy()
          here.push(f.name)
          self.check_input_cycle(next, here, seen)
        }
        _ => ()
      }
    }
  }
}

///|
/// §3.6.4: every input object is walked for a required-field cycle.
fn Checker::check_input_cycles(self : Checker) -> Unit {
  for t in self.schema.types {
    if t.kind is Input {
      self.check_input_cycle(t, [], [])
    }
  }
}

///|
/// §3.6.5: a union's members are object types, each named once.
fn Checker::check_unions(self : Checker) -> Unit {
  for u in self.schema.unions {
    if u.members.is_empty() {
      self.fail("Union type \{u.name} must include one or more types.")
    }
    let seen : Map[String, Unit] = Map([])
    for m in u.members {
      match self.schema.type_by_name(m) {
        Some(t) =>
          if !(t.kind is Object) {
            self.fail(
              "Union type \{u.name} can only include Object types, it cannot include \{m}.",
            )
          }
        None =>
          self.fail(
            "Union type \{u.name} can only include Object types, it cannot include \{m}.",
          )
      }
      if seen.get(m) is Some(_) {
        self.fail("Union type \{u.name} can only include type \{m} once.")
      } else {
        seen[m] = ()
      }
    }
  }
}

///|
/// §3.6.6: an enum's values are named once each, and none is `true`, `false` or
/// `null`, which are not names a document could write.
fn Checker::check_enums(self : Checker) -> Unit {
  for e in self.schema.enums {
    if e.values.is_empty() {
      self.fail("Enum type \{e.name} must define one or more values.")
    }
    let seen : Map[String, Unit] = Map([])
    for v in e.values {
      if v == "true" || v == "false" || v == "null" {
        self.fail("Enum type \{e.name} cannot include value: \{v}.")
      }
      if seen.get(v) is Some(_) {
        self.fail("Enum type \{e.name} can only include value '\{v}' once.")
      } else {
        seen[v] = ()
      }
    }
  }
}

///|
/// The places a directive may be used (§3.13).
fn is_directive_location(name : String) -> Bool {
  match name {
    "QUERY"
    | "MUTATION"
    | "SUBSCRIPTION"
    | "FIELD"
    | "FRAGMENT_DEFINITION"
    | "FRAGMENT_SPREAD"
    | "INLINE_FRAGMENT"
    | "VARIABLE_DEFINITION"
    | "SCHEMA"
    | "SCALAR"
    | "OBJECT"
    | "FIELD_DEFINITION"
    | "ARGUMENT_DEFINITION"
    | "INTERFACE"
    | "UNION"
    | "ENUM"
    | "ENUM_VALUE"
    | "INPUT_OBJECT"
    | "INPUT_FIELD_DEFINITION" => true
    _ => false
  }
}

///|
/// §3.6.8: a directive is defined once, its arguments are input types, and every
/// location it names is one of the specification's.
fn Checker::check_directives(self : Checker) -> Unit {
  let seen : Map[String, Unit] = Map([])
  for d in self.schema.directive_defs {
    if seen.get(d.name) is Some(_) {
      self.fail("Directive @\{d.name} can only be defined once.")
    } else {
      seen[d.name] = ()
    }
    if d.name.has_prefix("__") {
      self.fail(
        "Name '\{d.name}' must not begin with '__', which is reserved by GraphQL introspection.",
      )
    }
    if d.locations.is_empty() {
      self.fail("Directive @\{d.name} must include 1 or more locations.")
    }
    for loc in d.locations {
      if !is_directive_location(loc) {
        self.fail("Directive @\{d.name} may not be used on \{loc}.")
      }
    }
    for a in d.args {
      if !self.is_input_type(a.1) {
        self.fail(
          "The type of @\{d.name}(\{a.0}:) must be Input Type but got: \{rule_text(a.1)}.",
        )
      }
    }
  }
}

///|
/// Every problem the type system has with this schema, in the order the
/// specification states the rules: names, then each shape of type, then the
/// interfaces over them, then the roots that tie them together. An empty array
/// means the schema is one the specification allows.
///
/// The rules are §3's, not §5's: this asks whether the schema itself holds
/// together, where `validate` asks whether a document is right for it.
pub fn Schema::check(self : Schema) -> Array[@lang.GqlError] {
  let c : Checker = { schema: self, errors: [], }
  c.check_type_names()
  for t in self.types {
    c.check_fields(t)
  }
  c.check_enums()
  c.check_unions()
  c.check_directives()
  c.check_interfaces()
  c.check_input_cycles()
  c.check_roots()
  c.errors
}
