// The type system's own checks: §3 of the specification, asked of a `Schema`
// rather than of a document. `Schema::check` answers every problem it finds, so
// a schema assembled in code — or read back from SDL — can be held to the same
// rules a document is.

///|
/// The state of one pass over a schema: the schema itself and the errors found so
/// far.
priv struct Checker {
  schema : Schema
  errors : Array[@lang.GqlError]
}

///|
/// Record one problem.
fn Checker::fail(self : Checker, message : String) -> Unit {
  self.errors.push(@lang.GqlError::msg(message))
}

///|
/// Whether a value of `ty` may be sent in: a scalar, an enum, or an input object,
/// wrapped in any number of list and non-null markers (§3.6.1.4).
fn Checker::is_input_type(self : Checker, ty : GqlType) -> Bool {
  match ty {
    NonNull(inner) | ListOf(inner) => self.is_input_type(inner)
    Scalar(name) =>
      is_builtin_scalar(name) || self.schema.scalar_by_name(name) is Some(_)
    Named(name) =>
      match self.schema.type_by_name(name) {
        Some(t) => t.kind is Input
        None =>
          self.schema.enum_by_name(name) is Some(_) ||
          self.schema.scalar_by_name(name) is Some(_) ||
          is_builtin_scalar(name)
      }
  }
}

///|
/// Whether a value of `ty` may be handed out: a scalar, an enum, an object, an
/// interface, or a union, wrapped in any number of list and non-null markers.
fn Checker::is_output_type(self : Checker, ty : GqlType) -> Bool {
  match ty {
    NonNull(inner) | ListOf(inner) => self.is_output_type(inner)
    Scalar(name) =>
      is_builtin_scalar(name) || self.schema.scalar_by_name(name) is Some(_)
    Named(name) =>
      match self.schema.type_by_name(name) {
        Some(t) => !(t.kind is Input)
        None =>
          self.schema.enum_by_name(name) is Some(_) ||
          self.schema.union_by_name(name) is Some(_) ||
          self.schema.scalar_by_name(name) is Some(_) ||
          is_builtin_scalar(name)
      }
  }
}

///|
/// Whether `sub` may stand where `sup` is declared (§3.6.3.1): equal types, or a
/// non-null / list narrowing of one, or an object that is a member of the union
/// or an implementation of the interface.
fn Checker::is_sub_type(self : Checker, sub : GqlType, sup : GqlType) -> Bool {
  if sub == sup {
    return true
  }
  match (sub, sup) {
    (NonNull(a), NonNull(b)) => self.is_sub_type(a, b)
    (_, NonNull(_)) => false
    // A non-null type may stand where a nullable one is declared, the other way
    // round is a widening.
    (NonNull(a), _) => self.is_sub_type(a, sup)
    (ListOf(a), ListOf(b)) => self.is_sub_type(a, b)
    (_, ListOf(_)) | (ListOf(_), _) => false
    (Named(a), Named(b)) =>
      if a == b {
        true
      } else {
        match self.schema.union_by_name(b) {
          Some(u) => u.members.contains(a)
          None =>
            match self.schema.type_by_name(b) {
              Some(t) if t.kind is Interface =>
                match self.schema.type_by_name(a) {
                  Some(concrete) => concrete.interfaces.contains(b)
                  None => false
                }
              _ => false
            }
        }
      }
    _ => false
  }
}

///|
/// A type reference as an error reports it.
fn rule_text(ty : GqlType) -> String {
  type_sdl(ty)
}

///|
/// The names of every type the schema declares, in declaration order, with the
/// built-in scalars and the introspection types left out — those are the ones a
/// name may collide with.
fn declared_names(schema : Schema) -> Array[String] {
  let out : Array[String] = []
  for t in schema.types {
    out.push(t.name)
  }
  for e in schema.enums {
    out.push(e.name)
  }
  for u in schema.unions {
    out.push(u.name)
  }
  for s in schema.scalars {
    out.push(s.name)
  }
  out
}

///|
/// §3.9: the root operation types are named, exist, and are object types.
fn Checker::check_roots(self : Checker) -> Unit {
  let root = self.schema.type_by_name(self.schema.query)
  match root {
    None => self.fail("Query root type must be provided.")
    Some(t) =>
      if !(t.kind is Object) {
        self.fail(
          "Query root type must be Object type, it cannot be \{t.name}.",
        )
      }
  }
  for r in [self.schema.mutation, self.schema.subscription] {
    match r {
      None => ()
      Some(name) =>
        match self.schema.type_by_name(name) {
          None => self.fail("Root type '\{name}' is not defined in the schema.")
          Some(t) =>
            if !(t.kind is Object) {
              self.fail(
                "Root type '\{name}' must be Object type, it cannot be \{kind_keyword(t.kind)} '\{name}'.",
              )
            }
        }
    }
  }
}

///|
/// §3.6.1.1, §3.6.1.2 and §3.4: every type name is unique and none begins with
/// `__`, which introspection owns.
fn Checker::check_type_names(self : Checker) -> Unit {
  let seen : Map[String, Unit] = Map([])
  for name in declared_names(self.schema) {
    if seen.get(name) is Some(_) {
      self.fail("There can be only one type named '\{name}'.")
    } else {
      seen[name] = ()
    }
    if name.has_prefix("__") {
      self.fail(
        "Name '\{name}' must not begin with '__', which is reserved by GraphQL introspection.",
      )
    }
  }
}
