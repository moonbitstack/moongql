///|
/// Unified GraphQL execution configuration resolved with `@moonknob.Merge`
/// (`Preset < GqlConfig < Flat`).
pub(all) struct GqlConfig {
  max_depth : Int32
  max_cost : Int32
  max_aliases : Int32
  max_directives : Int32
  disable_introspection : Bool
}

///|
/// Default production-safe execution configuration.
pub fn GqlConfig::default() -> GqlConfig {
  {
    max_depth: 16,
    max_cost: 500,
    max_aliases: 32,
    max_directives: 64,
    disable_introspection: false,
  }
}

///|
/// Convert this config into a `@valid.Budget` for static pre-execution analysis.
pub fn GqlConfig::budget(self : GqlConfig) -> @valid.Budget {
  @valid.Budget::new(
    max_depth=self.max_depth,
    max_cost=self.max_cost,
    max_aliases=self.max_aliases,
    max_directives=self.max_directives,
  )
}

///|
/// Merge a base `GqlConfig` with optional flat overrides using `@moonknob`.
pub fn GqlConfig::resolve(
  base~ : GqlConfig = GqlConfig::default(),
  max_depth? : Int32,
  max_cost? : Int32,
  max_aliases? : Int32,
  max_directives? : Int32,
  disable_introspection? : Bool,
  wins~ : @moonknob.Wins = @moonknob.Wins::Extra,
) -> GqlConfig {
  let m = @moonknob.Merge::new(wins)
  {
    max_depth: m.pick("max_depth", base.max_depth, max_depth),
    max_cost: m.pick("max_cost", base.max_cost, max_cost),
    max_aliases: m.pick("max_aliases", base.max_aliases, max_aliases),
    max_directives: m.pick(
      "max_directives",
      base.max_directives,
      max_directives,
    ),
    disable_introspection: m.pick(
      "disable_introspection",
      base.disable_introspection,
      disable_introspection,
    ),
  }
}

///|
/// Classify a `FieldError` for `@moonward` retry/circuit policies.
pub impl @moonward.ErrorClassified for FieldError with fn error_class(_self) {
  @moonward.ErrorClass::Refused
}

///|
/// Whether a document requests introspection (`__schema` or `__type`).
pub fn uses_introspection(doc : @lang.Document) -> Bool {
  for d in doc.definitions {
    match d {
      @lang.OperationDef(op) =>
        if selection_has_introspection(op.selection_set) {
          return true
        }
      @lang.FragmentDef(fr) =>
        if selection_has_introspection(fr.selection_set) {
          return true
        }
      _ => ()
    }
  }
  false
}

///|
fn selection_has_introspection(sels : Array[@lang.Selection]) -> Bool {
  for s in sels {
    match s {
      @lang.FieldSel(f) => {
        if f.name == "__schema" || f.name == "__type" {
          return true
        }
        if selection_has_introspection(f.selection_set) {
          return true
        }
      }
      @lang.InlineFragmentSel(_, _, sub, _) =>
        if selection_has_introspection(sub) {
          return true
        }
      @lang.FragmentSpreadSel(_, _, _) => ()
    }
  }
  false
}

///|
/// Guard a document with `GqlConfig` (introspection flag + 4D static budget)
/// before calling any resolver.
pub fn guard_document(
  doc : @lang.Document,
  config : GqlConfig,
) -> Array[@lang.GqlError] {
  let errs : Array[@lang.GqlError] = []
  if config.disable_introspection && uses_introspection(doc) {
    errs.push(@lang.GqlError::msg("introspection is disabled"))
  }
  errs.append(@valid.check_budget(doc, config.budget()))
  errs
}
