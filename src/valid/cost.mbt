///|
/// Four-dimensional static query budget (`depth`, `cost`, `aliases`, `directives`)
/// analyzed before any resolver runs.
pub(all) struct Budget {
  max_depth : Int32
  max_cost : Int32
  max_aliases : Int32
  max_directives : Int32
}

///|
/// Default production-safe query budget.
pub fn Budget::default() -> Budget {
  { max_depth: 16, max_cost: 500, max_aliases: 32, max_directives: 64, }
}

///|
/// Create a custom four-dimensional query budget.
pub fn Budget::new(
  max_depth~ : Int32 = 16,
  max_cost~ : Int32 = 500,
  max_aliases~ : Int32 = 32,
  max_directives~ : Int32 = 64,
) -> Budget {
  { max_depth, max_cost, max_aliases, max_directives, }
}

///|
/// Result of analyzing a GraphQL document against a 4D budget.
pub(all) struct CostReport {
  depth : Int32
  cost : Int32
  aliases : Int32
  directives : Int32
}

///|
/// Whether this report fits inside `budget`.
pub fn CostReport::within(self : CostReport, budget : Budget) -> Bool {
  self.depth <= budget.max_depth &&
  self.cost <= budget.max_cost &&
  self.aliases <= budget.max_aliases &&
  self.directives <= budget.max_directives
}

///|
/// Analyze a parsed GraphQL `Document` and compute its `(depth, cost, aliases, directives)`
/// without invoking any resolver.
pub fn analyze_cost(doc : @lang.Document) -> CostReport {
  let frags : Map[String, @lang.FragmentDefinition] = Map([])
  for d in doc.definitions {
    match d {
      @lang.FragmentDef(f) => frags[f.name] = f
      _ => ()
    }
  }
  let mut max_depth = 0
  let mut total_cost = 0
  let mut total_aliases = 0
  let mut total_directives = 0
  for d in doc.definitions {
    match d {
      @lang.OperationDef(op) => {
        total_directives = total_directives + op.directives.length()
        let (dep, cst, ali, dir) = walk_selections(
          op.selection_set,
          frags,
          [],
          1,
        )
        if dep > max_depth {
          max_depth = dep
        }
        total_cost = total_cost + cst
        total_aliases = total_aliases + ali
        total_directives = total_directives + dir
      }
      _ => ()
    }
  }
  {
    depth: max_depth,
    cost: total_cost,
    aliases: total_aliases,
    directives: total_directives,
  }
}

///|
fn walk_selections(
  sels : Array[@lang.Selection],
  frags : Map[String, @lang.FragmentDefinition],
  seen : Array[String],
  level : Int32,
) -> (Int32, Int32, Int32, Int32) {
  let mut max_depth = if sels.is_empty() { 0 } else { level }
  let mut cost = 0
  let mut aliases = 0
  let mut directives = 0
  for s in sels {
    match s {
      @lang.FieldSel(f) => {
        cost = cost + 1
        if f.alias_ is Some(_) {
          aliases = aliases + 1
        }
        directives = directives + f.directives.length()
        let mult = arg_multiplier(f.arguments)
        if !f.selection_set.is_empty() {
          let (cd, cc, ca, cdir) = walk_selections(
            f.selection_set,
            frags,
            seen,
            level + 1,
          )
          if cd > max_depth {
            max_depth = cd
          }
          cost = cost + cc * mult
          aliases = aliases + ca
          directives = directives + cdir
        }
      }
      @lang.InlineFragmentSel(_, dirs, sub, _) => {
        directives = directives + dirs.length()
        let (cd, cc, ca, cdir) = walk_selections(sub, frags, seen, level)
        if cd > max_depth {
          max_depth = cd
        }
        cost = cost + cc
        aliases = aliases + ca
        directives = directives + cdir
      }
      @lang.FragmentSpreadSel(name, dirs, _) => {
        directives = directives + dirs.length()
        if !seen.contains(name) {
          match frags.get(name) {
            Some(fr) => {
              let next_seen = seen.copy()
              next_seen.push(name)
              directives = directives + fr.directives.length()
              let (cd, cc, ca, cdir) = walk_selections(
                fr.selection_set,
                frags,
                next_seen,
                level,
              )
              if cd > max_depth {
                max_depth = cd
              }
              cost = cost + cc
              aliases = aliases + ca
              directives = directives + cdir
            }
            None => ()
          }
        }
      }
    }
  }
  (max_depth, cost, aliases, directives)
}

///|
fn parse_pos_int(s : String) -> Int32 {
  let mut val = 0
  for ch in s {
    if ch < '0' || ch > '9' {
      return 1
    }
    val = val * 10 + (ch.to_int() - '0'.to_int())
    if val >= 1000 {
      return 1000
    }
  }
  if val > 1 {
    val
  } else {
    1
  }
}

///|
fn arg_multiplier(args : Array[@lang.Argument]) -> Int32 {
  for a in args {
    if a.name == "first" || a.name == "last" || a.name == "limit" {
      match a.value {
        @lang.IntValue(s) => return parse_pos_int(s)
        _ => ()
      }
    }
  }
  1
}

///|
/// Check a parsed GraphQL document against a 4D `Budget`.
/// Returns an array of `@lang.GqlError` violations (empty if within budget).
pub fn check_budget(
  doc : @lang.Document,
  budget : Budget,
) -> Array[@lang.GqlError] {
  let report = analyze_cost(doc)
  let errs : Array[@lang.GqlError] = []
  if report.depth > budget.max_depth {
    errs.push(
      @lang.GqlError::msg(
        "query depth \{report.depth} exceeds maximum \{budget.max_depth}",
      ),
    )
  }
  if report.cost > budget.max_cost {
    errs.push(
      @lang.GqlError::msg(
        "query cost \{report.cost} exceeds maximum \{budget.max_cost}",
      ),
    )
  }
  if report.aliases > budget.max_aliases {
    errs.push(
      @lang.GqlError::msg(
        "query alias count \{report.aliases} exceeds maximum \{budget.max_aliases}",
      ),
    )
  }
  if report.directives > budget.max_directives {
    errs.push(
      @lang.GqlError::msg(
        "query directive count \{report.directives} exceeds maximum \{budget.max_directives}",
      ),
    )
  }
  errs
}
