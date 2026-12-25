// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Open seam for executable query/field directives registered on `Resolvers`.
///
/// Unlike schema-level `FieldDirectiveHook` callbacks (which cannot read
/// `ResolveInfo` or raise typed `FieldError`s), a `DirectiveHandler` receives
/// the full field `ResolveInfo`, coerced directive arguments, and completed
/// field value, and may transform the value or reject it with `FieldError`.
pub(open) trait DirectiveHandler {
  fn transform(Self, ResolveInfo, Map[String, Json], Json) -> Json raise FieldError
}

///|
/// Register a custom executable directive handler for `@name` on `Resolvers`.
pub fn Resolvers::directive(
  self : Resolvers,
  name : String,
  handler : &DirectiveHandler,
) -> Unit {
  self.directives[name] = handler
}

///|
/// Apply any `DirectiveHandler`s registered on `Resolvers` for `directives`,
/// skipping built-in flow directives (`@skip`, `@include`, `@defer`, `@stream`).
/// Returns `(value, failed)` where `failed` is `true` when a handler raised
/// `FieldError` (already recorded in `self.errors`).
fn Exec::apply_directive_handlers(
  self : Exec,
  directives : Array[@lang.Directive],
  info : ResolveInfo,
  path : Array[Json],
  value : Json,
) -> (Json, Bool) {
  let mut out = value
  for d in directives {
    if d.name == "skip" ||
      d.name == "include" ||
      d.name == "defer" ||
      d.name == "stream" {
      continue
    }
    match self.resolvers.directives.get(d.name) {
      Some(handler) => {
        let args : Map[String, Json] = Map([])
        for a in d.arguments {
          args[a.name] = self.value_to_json(a.value)
        }
        out = handler.transform(info, args, out) catch {
          e => {
            self.add_field_error(e, path, d.pos)
            return (Json::null(), true)
          }
        }
      }
      None => ()
    }
  }
  (out, false)
}
