///|
/// Document-level validation rules (GraphQL spec §5), the ones that range over the
/// whole document rather than a single selection: operation-name uniqueness and
/// the lone-anonymous-operation rule (§5.2), fragment-name uniqueness (§5.5.1.1),
/// the no-unused-fragments rule (§5.5.1.4), and cycle detection on fragment
/// spreads (§5.5.2.2), plus the variable-usage collector the per-operation checks
/// (§5.8.4) rely on. These complement the per-selection rules in `validate.mbt`.

///|
/// §5.2.1.1 (Operation Name Uniqueness) and §5.2.2.1 (Lone Anonymous Operation):
/// no two operations may share a name, and an anonymous operation must be the only
/// operation in the document.
fn Validator::check_operation_names(
  self : Validator,
  doc : @lang.Document,
) -> Unit {
  let names : Array[String] = []
  let anon : Array[@lang.Pos] = []
  let mut total = 0
  for def in doc.definitions {
    match def {
      @lang.OperationDef(op) => {
        total = total + 1
        match op.name {
          Some(n) => {
            if str_in(names, n) {
              self.err_at(
                "There can be only one operation named '" + n + "'",
                op.pos,
              )
            }
            names.push(n)
          }
          None => anon.push(op.pos)
        }
      }
      @lang.FragmentDef(_) | @lang.TypeSystemDef(_) => ()
    }
  }
  if anon.length() > 0 && total > 1 {
    self.err_at(
      "This anonymous operation must be the only defined operation in the document",
      anon[0],
    )
  }
}

///|
/// §5.5.1.1 (Fragment Name Uniqueness): no two fragment definitions may share a
/// name.
fn Validator::check_fragment_uniqueness(
  self : Validator,
  doc : @lang.Document,
) -> Unit {
  let names : Array[String] = []
  for def in doc.definitions {
    match def {
      @lang.FragmentDef(fr) => {
        if str_in(names, fr.name) {
          self.err_at(
            "There can be only one fragment named '" + fr.name + "'",
            fr.pos,
          )
        }
        names.push(fr.name)
      }
      @lang.OperationDef(_) | @lang.TypeSystemDef(_) => ()
    }
  }
}

///|
/// Collect the fragment names spread anywhere within `selections`, following the
/// spreads transitively through the fragments they reference (used to compute the
/// set of fragments reachable from an operation).
fn Validator::collect_spreads(
  self : Validator,
  selections : Array[@lang.Selection],
  out : Array[String],
) -> Unit {
  for sel in selections {
    match sel {
      FieldSel(f) => self.collect_spreads(f.selection_set, out)
      FragmentSpreadSel(name, _, _) =>
        if !str_in(out, name) {
          out.push(name)
          match self.fragments.get(name) {
            Some(fr) => self.collect_spreads(fr.selection_set, out)
            None => ()
          }
        }
      InlineFragmentSel(_, _, sels, _) => self.collect_spreads(sels, out)
    }
  }
}

///|
/// §5.5.1.4 (Fragments Must Be Used): every defined fragment must be spread,
/// transitively, from at least one operation.
fn Validator::check_fragments_used(
  self : Validator,
  doc : @lang.Document,
) -> Unit {
  let reachable : Array[String] = []
  for def in doc.definitions {
    match def {
      @lang.OperationDef(op) =>
        self.collect_spreads(op.selection_set, reachable)
      @lang.FragmentDef(_) | @lang.TypeSystemDef(_) => ()
    }
  }
  for def in doc.definitions {
    match def {
      @lang.TypeSystemDef(_) => ()
      @lang.FragmentDef(fr) =>
        if !str_in(reachable, fr.name) {
          self.err_at("Fragment '" + fr.name + "' is never used", fr.pos)
        }
      @lang.OperationDef(_) => ()
    }
  }
}

///|
/// The fragment names spread directly within `selections` (descending through
/// inline fragments and fields but not following a spread into its fragment body).
fn Validator::direct_spreads(
  self : Validator,
  selections : Array[@lang.Selection],
  out : Array[String],
) -> Unit {
  for sel in selections {
    match sel {
      FieldSel(f) => self.direct_spreads(f.selection_set, out)
      FragmentSpreadSel(name, _, _) => if !str_in(out, name) { out.push(name) }
      InlineFragmentSel(_, _, sels, _) => self.direct_spreads(sels, out)
    }
  }
}

///|
/// Whether the fragment `current` can, by following spreads, reach `start`.
/// `visited` guards against revisiting a fragment so the walk terminates even on a
/// cyclic graph.
fn Validator::fragment_reaches(
  self : Validator,
  start : String,
  current : String,
  visited : Array[String],
) -> Bool {
  match self.fragments.get(current) {
    None => false
    Some(fr) => {
      let spreads : Array[String] = []
      self.direct_spreads(fr.selection_set, spreads)
      for s in spreads {
        if s == start {
          return true
        }
        if !str_in(visited, s) {
          visited.push(s)
          if self.fragment_reaches(start, s, visited) {
            return true
          }
        }
      }
      false
    }
  }
}
