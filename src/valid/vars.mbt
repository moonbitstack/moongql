///|
/// §5.8.5 for the argument positions inside the fragments an operation spreads. A
/// fragment is validated on its own, where nothing knows which operation's
/// variables it will be handed, so its positions are checked here instead — once
/// per operation that can reach it. `inside` starts false because the operation's
/// own arguments were already checked as the selection set was validated; it turns
/// true on entering a fragment body.
fn Validator::check_spread_var_usages(
  self : Validator,
  type_name : String,
  selections : Array[@lang.Selection],
  vars : Array[@lang.VariableDefinition],
  inside : Bool,
  seen : Array[String],
) -> Unit {
  for sel in selections {
    match sel {
      FieldSel(f) => {
        if inside {
          self.check_directive_var_usages(f.directives, vars)
        }
        let fdef = match self.lookup_type(type_name) {
          Some(t) => t.field_by_name(f.name)
          None => None
        }
        match fdef {
          None => ()
          Some(fd) => {
            if inside {
              for a in f.arguments {
                for da in fd.args {
                  if da.0 == a.name {
                    self.check_var_usage(
                      a.value,
                      da.1,
                      fd.arg_defaults.get(a.name) is Some(_),
                      Some(vars),
                      a.pos,
                    )
                  }
                }
              }
            }
            self.check_spread_var_usages(
              fd.typ.named_base(),
              f.selection_set,
              vars,
              inside,
              seen,
            )
          }
        }
      }
      InlineFragmentSel(cond, dirs, sels, _) => {
        if inside {
          self.check_directive_var_usages(dirs, vars)
        }
        let inner = match cond {
          Some(c) => c
          None => type_name
        }
        self.check_spread_var_usages(inner, sels, vars, inside, seen)
      }
      FragmentSpreadSel(name, dirs, _) => {
        if inside {
          self.check_directive_var_usages(dirs, vars)
        }
        if !str_in(seen, name) && !str_in(self.cyclic, name) {
          seen.push(name)
          match self.fragments.get(name) {
            Some(fr) =>
              self.check_spread_var_usages(
                fr.type_condition,
                fr.selection_set,
                vars,
                true,
                seen,
              )
            None => ()
          }
        }
      }
    }
  }
}

///|
/// §5.8.5 for the arguments of a directive list, against the declared argument
/// types of each directive.
fn Validator::check_directive_var_usages(
  self : Validator,
  directives : Array[@lang.Directive],
  vars : Array[@lang.VariableDefinition],
) -> Unit {
  for d in directives {
    match self.directive_def(d.name) {
      None => ()
      Some(def) =>
        for a in d.arguments {
          for da in def.args {
            if da.0 == a.name {
              self.check_var_usage(a.value, da.1, false, Some(vars), a.pos)
            }
          }
        }
    }
  }
}

///|
/// SingleRootField (spec §5.2.3.1): a subscription must select exactly one root
/// field after fragment expansion, and it must not be an introspection field.
fn Validator::check_single_root_field(
  self : Validator,
  op : @lang.OperationDefinition,
) -> Unit {
  let fields : Array[@lang.QueryField] = []
  self.collect_root_fields(op.selection_set, Map([]), fields)
  let keys : Array[String] = []
  for f in fields {
    let key = match f.alias_ {
      Some(a) => a
      None => f.name
    }
    if !str_in(keys, key) {
      keys.push(key)
    }
  }
  if keys.length() != 1 {
    self.err_at(
      "Subscription operation must select exactly one root field",
      op.pos,
    )
  } else if @schema.is_meta_field(fields[0].name) {
    self.err_at(
      "Subscription root field '" +
      fields[0].name +
      "' must not be an introspection field",
      fields[0].pos,
    )
  }
}

///|
/// Gather the root-level fields of a selection set, expanding fragment spreads
/// and inline fragments (used to count a subscription's root fields).
fn Validator::collect_root_fields(
  self : Validator,
  selections : Array[@lang.Selection],
  visited : Map[String, Bool],
  out : Array[@lang.QueryField],
) -> Unit {
  for sel in selections {
    match sel {
      FieldSel(f) => out.push(f)
      FragmentSpreadSel(name, _, _) =>
        if !(visited.get(name) is Some(true)) {
          visited[name] = true
          match self.fragments.get(name) {
            Some(frag) =>
              self.collect_root_fields(frag.selection_set, visited, out)
            None => ()
          }
        }
      InlineFragmentSel(_, _, sels, _) =>
        self.collect_root_fields(sels, visited, out)
    }
  }
}

///|
/// Validate a fragment definition: its type condition must exist, and its body
/// must be valid against that type. Variable references inside are checked at the
/// operations that spread it.
fn Validator::check_fragment(
  self : Validator,
  frag : @lang.FragmentDefinition,
) -> Unit {
  self.check_directives(frag.directives, None, "FRAGMENT_DEFINITION")
  if self.type_exists(frag.type_condition) {
    self.check_selection_set(
      frag.type_condition,
      frag.selection_set,
      None,
      frag.pos,
    )
  } else {
    self.err_at(
      "Fragment '" +
      frag.name +
      "' has unknown type condition '" +
      frag.type_condition +
      "'",
      frag.pos,
    )
  }
}

///|
/// §5.1.1: a document is only executable when every definition in it is. A
/// type-system definition — the SDL a schema is written in — is not, so a document
/// that carries one is refused here rather than executed with it silently
/// ignored.
fn Validator::check_executable_def(
  self : Validator,
  t : @lang.TypeSystemDefinition,
) -> Unit {
  let named = if t.name != "" {
    t.name
  } else if t.kind != "" {
    // `extend schema` names the schema, which is the kind it extends.
    t.kind
  } else {
    t.keyword
  }
  self.err_at("The '" + named + "' definition is not executable", t.pos)
}

///|
/// Validate a whole document against `schema`, returning all errors found (an
/// empty array means the document is valid and ready to execute).
pub fn validate(
  schema : @schema.Schema,
  doc : @lang.Document,
) -> Array[@lang.GqlError] {
  let v = {
    schema,
    fragments: @lang.collect_fragments(doc),
    cyclic: [],
    errors: [],
  }
  v.check_operation_names(doc)
  v.check_fragment_uniqueness(doc)
  v.check_fragment_cycles(doc)
  let mut has_op = false
  for def in doc.definitions {
    match def {
      @lang.OperationDef(op) => {
        has_op = true
        v.check_operation(op)
      }
      @lang.FragmentDef(frag) => v.check_fragment(frag)
      @lang.TypeSystemDef(t) => v.check_executable_def(t)
    }
  }
  if !has_op {
    v.err("Document contains no operations")
  }
  v.check_fragments_used(doc)
  v.errors
}
