///|
/// The GraphQL validator (spec §5, the subset that matters before execution):
/// every selected field exists on its parent type, leaf fields carry no
/// sub-selection while composite fields require one, field arguments are declared
/// (and required arguments supplied), fragment spreads name existing fragments,
/// fragment type conditions name existing types, and every referenced variable
/// is defined with a type that exists. Errors are collected, not raised, so
/// `execute` can report them all in one `{ errors }` response.

///|
/// Validator state: the schema, the document's fragments, the fragments that lie
/// on a spread cycle, and the error list.
priv struct Validator {
  schema : @schema.Schema
  fragments : Map[String, @lang.FragmentDefinition]
  cyclic : Array[String]
  errors : Array[@lang.GqlError]
}

///|
/// Look up an output object/interface/input or synthetic introspection type.
fn Validator::lookup_type(
  self : Validator,
  name : String,
) -> @schema.ObjectType? {
  match self.schema.type_by_name(name) {
    Some(t) => Some(t)
    None => @schema.introspection_type_def(name)
  }
}

///|
/// Whether `name` is a leaf type (scalar or enum) with no selectable subfields.
fn Validator::is_leaf(self : Validator, name : String) -> Bool {
  @schema.is_builtin_scalar(name) ||
  self.schema.enum_by_name(name) is Some(_) ||
  self.schema.scalar_by_name(name) is Some(_) ||
  name == "__TypeKind" ||
  name == "__DirectiveLocation"
}

///|
/// The base named type of a query-grammar `TypeRef` (unwrapping `!` and `[]`).
fn typeref_base(t : @lang.TypeRef) -> String {
  match t {
    NamedType(n) => n
    ListType(inner) => typeref_base(inner)
    NonNullType(inner) => typeref_base(inner)
  }
}

///|
/// Whether `needle` occurs in `hay`.
fn str_in(hay : Array[String], needle : String) -> Bool {
  for s in hay {
    if s == needle {
      return true
    }
  }
  false
}

///|
/// Record a validation error about the node at `pos`, which the response reports
/// as the error's `locations` (§7.1.2).
fn Validator::err_at(
  self : Validator,
  message : String,
  pos : @lang.Pos,
) -> Unit {
  self.errors.push(@lang.GqlError::at(message, pos))
}

///|
/// Record a validation error about the document as a whole rather than any one
/// node in it — the only case §7.1.2 leaves without `locations`.
fn Validator::err(self : Validator, message : String) -> Unit {
  self.errors.push(@lang.GqlError::msg(message))
}

///|
/// The definition of `name` among an operation's variables, if it declares one.
fn var_def(
  vds : Array[@lang.VariableDefinition],
  name : String,
) -> @lang.VariableDefinition? {
  for vd in vds {
    if vd.variable == name {
      return Some(vd)
    }
  }
  None
}

///|
/// Check every `$variable` referenced by a value is defined (when `defined` is
/// `Some`; fragment bodies pass `None` since their variables come from the
/// operation that spreads them).
fn Validator::check_value_vars(
  self : Validator,
  v : @lang.Value,
  defined : Array[@lang.VariableDefinition]?,
  pos : @lang.Pos,
) -> Unit {
  match defined {
    None => return
    Some(vds) =>
      match v {
        Variable(n) =>
          if var_def(vds, n) is None {
            self.err_at("Variable '$" + n + "' is not defined", pos)
          }
        ListValue(items) =>
          for it in items {
            self.check_value_vars(it, defined, pos)
          }
        ObjectValue(fields) =>
          for kv in fields {
            self.check_value_vars(kv.1, defined, pos)
          }
        _ => ()
      }
  }
}

///|
/// The definition of the directive `name`: a built-in executable directive
/// (`@skip`/`@include`) or a user-registered one, else `None` for an undefined
/// directive.
fn Validator::directive_def(
  self : Validator,
  name : String,
) -> @schema.DirectiveDef? {
  match @schema.builtin_exec_directive(name) {
    Some(d) => Some(d)
    None => self.schema.directive_def_by_name(name)
  }
}

///|
/// Report duplicate argument names in an argument list (spec §5.4.2, Argument
/// Uniqueness), for a field or a directive named `owner`.
fn Validator::check_arg_uniqueness(
  self : Validator,
  args : Array[@lang.Argument],
  owner : String,
) -> Unit {
  let seen : Array[String] = []
  for a in args {
    if str_in(seen, a.name) {
      self.err_at(
        "Duplicate argument '" + a.name + "' on '" + owner + "'",
        a.pos,
      )
    }
    seen.push(a.name)
  }
}

///|
/// Validate a directive list at type-system/executable `location`: every directive
/// is defined (§5.7.1), used at an allowed location (§5.7.2), and — unless declared
/// repeatable — appears at most once (§5.7.3); its arguments are unique (§5.4.2),
/// declared and complete (§5.7.4), and their variable references are defined.
fn Validator::check_directives(
  self : Validator,
  directives : Array[@lang.Directive],
  defined : Array[@lang.VariableDefinition]?,
  location : String,
) -> Unit {
  let seen : Array[String] = []
  for d in directives {
    self.check_arg_uniqueness(d.arguments, "@" + d.name)
    match self.directive_def(d.name) {
      None => {
        self.err_at("Unknown directive '@" + d.name + "'", d.pos)
        for a in d.arguments {
          self.check_value_vars(a.value, defined, a.pos)
        }
      }
      Some(def) => {
        if !str_in(def.locations, location) {
          self.err_at(
            "Directive '@" + d.name + "' may not be used on " + location,
            d.pos,
          )
        }
        if str_in(seen, d.name) && !def.is_repeatable {
          self.err_at(
            "Directive '@" +
            d.name +
            "' can only be used once at this location (it is not repeatable)",
            d.pos,
          )
        }
        self.check_directive_args(d, def, defined)
      }
    }
    seen.push(d.name)
  }
}

///|
/// Validate a directive's arguments against its definition (§5.4.1 Argument Names
/// and §5.4.2.1 Required Arguments, at a directive rather than a field): every
/// supplied argument is declared, its value fits the declared type, and every
/// non-null argument is supplied. Without this `@skip(iff: true)` and a bare
/// `@skip` both reached the executor, which then read a missing `if` as false.
fn Validator::check_directive_args(
  self : Validator,
  d : @lang.Directive,
  def : @schema.DirectiveDef,
  defined : Array[@lang.VariableDefinition]?,
) -> Unit {
  let owner = "directive '@" + d.name + "'"
  for a in d.arguments {
    self.check_value_vars(a.value, defined, a.pos)
    let mut declared = false
    for da in def.args {
      if da.0 == a.name {
        declared = true
        self.check_value_type(
          a.value,
          da.1,
          "argument '" + a.name + "' of " + owner,
          a.pos,
        )
        self.check_var_usage(a.value, da.1, false, defined, a.pos)
      }
    }
    if !declared {
      self.err_at("Unknown argument '" + a.name + "' on " + owner, a.pos)
    }
  }
  for da in def.args {
    // An argument with a default value is not required (§5.4.2.1): the executor
    // supplies the default when the document leaves it out.
    if da.1 is NonNull(_) && def.arg_defaults.get(da.0) is None {
      let mut supplied = false
      for a in d.arguments {
        if a.name == da.0 {
          supplied = true
        }
      }
      if !supplied {
        self.err_at(
          "Directive '@" +
          d.name +
          "' is missing required argument '" +
          da.0 +
          "'",
          d.pos,
        )
      }
    }
  }
}
