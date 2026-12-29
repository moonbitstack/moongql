///|
/// The GraphQL execution engine: it walks a validated `Document` against a
/// `Schema` using a resolver map, then serialises `{ data, errors }` to JSON.
/// This is the "can actually run" half of moongql — `execute` turns a query
/// string, variable values, a root value and a context into a real response,
/// mirroring `graphql-core`'s `execute` (which strawberry drives).
///
/// Faithful equivalences to strawberry's Python (see README design notes):
/// resolvers are explicit `(ResolveInfo) -> Json` functions keyed by
/// `"Type.field"` rather than methods discovered by reflection, and the field
/// return type drives leaf/composite completion the same way graphql-core's
/// `complete_value` does.

///|
/// The information a field resolver receives: the resolved parent object (as
/// JSON), the coerced arguments, the shared context value, and the field's name.
/// A resolver returns the field's value as JSON (an object for composite types,
/// whose sub-fields are then resolved against it) and may `raise FieldError`
/// to surface a field error.
pub(all) struct ResolveInfo {
  parent : Json
  args : Map[String, Json]
  ctx : Json
  field_name : String
  selection : Array[String]
  mut di_scope : @moondi.Scope?
}

///|
pub fn ResolveInfo::with_di_scope(
  self : ResolveInfo,
  scope : @moondi.Scope,
) -> ResolveInfo {
  self.di_scope = Some(scope)
  self
}

///|
pub fn ResolveInfo::di_scope(self : ResolveInfo) -> @moondi.Scope? {
  self.di_scope
}

///|
#callsite(autofill(loc))
pub fn[T] ResolveInfo::resolve(
  self : ResolveInfo,
  key : @moondi.Key[T],
  loc~ : SourceLoc,
) -> T raise {
  match self.di_scope {
    Some(s) => s.get(key, loc~)
    None => fail("ResolveInfo has no @moondi.Scope bound at \{loc}")
  }
}

///|
/// Whether the document asks for the response key `name` under this field. A
/// resolver that builds a query from the request — the ORM projection, a Relay
/// `node` — asks this rather than fetching everything.
pub fn ResolveInfo::reads(self : ResolveInfo, name : String) -> Bool {
  for key in self.selection {
    if key == name {
      return true
    }
  }
  false
}

///|
/// Read a named argument as JSON, or `Json::null()` when it was not supplied.
pub fn ResolveInfo::arg(self : ResolveInfo, name : String) -> Json {
  match self.args.get(name) {
    Some(v) => v
    None => Json::null()
  }
}

///|
/// An error raised by a field resolver; its message is reported in the response
/// `errors` list with the field's response path.
pub(all) suberror FieldError {
  FieldError(String)
  FieldErrorExt(String, Map[String, Json])
}

///|
/// A registry of field resolvers, keyed by `"TypeName.fieldName"`. Fields with
/// no registered resolver fall back to the default resolver, which reads the
/// field's name off the parent JSON object (matching graphql-core's
/// `default_field_resolver`).
///
/// It also holds the two hooks that answer "which object type is this value?" at
/// an interface or union position, the equivalents of graphql-core's
/// `resolve_type` and `is_type_of`.
pub struct Resolvers {
  map : Map[String, (ResolveInfo) -> Json raise FieldError]
  async_map : Map[String, async (ResolveInfo) -> Json]
  permissions : Map[String, (ResolveInfo) -> Bool]
  extensions : Array[&Extension]
  directives : Map[String, &DirectiveHandler]
  type_hooks : Map[String, (Json, Json) -> String?]
  instance_hooks : Map[String, (Json, Json) -> Bool]
}

///|
/// Create an empty resolver registry.
pub fn Resolvers::new() -> Resolvers {
  {
    map: Map([]),
    async_map: Map([]),
    permissions: Map([]),
    extensions: [],
    directives: Map([]),
    type_hooks: Map([]),
    instance_hooks: Map([]),
  }
}

///|
/// Register `resolver` for field `field_name` on type `type_name`.
pub fn Resolvers::field(
  self : Resolvers,
  type_name : String,
  field_name : String,
  resolver : (ResolveInfo) -> Json raise FieldError,
) -> Unit {
  self.map[type_name + "." + field_name] = resolver
}

///|
/// Register `resolver` for `TypeName.fieldName` as one that waits. The
/// asynchronous engine prefers it over a synchronous registration of the same
/// field; the synchronous engine cannot run it and uses the synchronous one.
pub fn Resolvers::field_async(
  self : Resolvers,
  type_name : String,
  field_name : String,
  resolver : async (ResolveInfo) -> Json,
) -> Unit {
  self.async_map[type_name + "." + field_name] = resolver
}

///|
/// Ask `permission` before the field is resolved. A field that answers `false`
/// is refused with a `not permitted` field error, at the field's own path, and
/// its resolver is never called.
pub fn Resolvers::permission(
  self : Resolvers,
  type_name : String,
  field_name : String,
  permission : (ResolveInfo) -> Bool,
) -> Unit {
  self.permissions[type_name + "." + field_name] = permission
}

///|
/// Register a hook (`Extension`): it sees every field before it is resolved, and
/// the value after it is completed. Tracing, metrics and a field-level cache are
/// extensions rather than branches inside the engine. `extend` itself is a
/// keyword, so the registration is named after what it adds.
pub fn Resolvers::hook(self : Resolvers, extension : &Extension) -> Unit {
  self.extensions.push(extension)
}

///|
/// Answer which object type a value at the interface or union `type_name` is.
/// The hook receives the value and the request context and returns the object
/// type's name, or `None` when it is not one this hook knows. It is asked before
/// the value's own `__typename`, so a resolver that classifies values itself does
/// not depend on the executor's convention.
pub fn Resolvers::resolve_type(
  self : Resolvers,
  type_name : String,
  hook : (Json, Json) -> String?,
) -> Unit {
  self.type_hooks[type_name] = hook
}

///|
/// Answer whether a value belongs to the object type `type_name` — the
/// counterpart of graphql-core's `is_type_of`, asked of each possible type in
/// turn when neither a `resolve_type` hook nor a `__typename` decided it.
pub fn Resolvers::is_type_of(
  self : Resolvers,
  type_name : String,
  hook : (Json, Json) -> Bool,
) -> Unit {
  self.instance_hooks[type_name] = hook
}

///|
/// Build a JSON object from ordered `(key, value)` entries, preserving order.
fn jobj(entries : Array[(String, Json)]) -> Json {
  let m : Map[String, Json] = Map([])
  for e in entries {
    m[e.0] = e.1
  }
  Json(m)
}

///|
/// Interpret a JSON value as a boolean (`true`/`false`), or `None` otherwise.
fn json_bool(j : Json) -> Bool? {
  match j {
    True => Some(true)
    False => Some(false)
    _ => None
  }
}

///|
/// Turn a numeric literal's source text into a JSON number. GraphQL int/float
/// literal syntax is a subset of JSON number syntax, so the lexer-validated text
/// parses directly; malformed text (unreachable for well-formed input) is null.
fn parse_number_json(s : String) -> Json {
  @moonjson.loads(s, flavor=@moonjson.strict) catch {
    _ => Json::null()
  }
}

///|
/// Internal signal used to bubble a null from a non-null position up to the
/// nearest nullable field, per the GraphQL "errors and non-nullability" rules.
priv suberror NullBubble

///|
/// The per-request executor state: the schema, resolvers, the document's named
/// fragments, the coerced variable values, the context value, and the running
/// error list.
priv struct Exec {
  schema : @schema.Schema
  resolvers : Resolvers
  fragments : Map[String, @lang.FragmentDefinition]
  variables : Map[String, Json]
  ctx : Json
  errors : Array[@lang.GqlError]
  pending : Array[Pending]
  // The next id a piece of postponed work takes, in one cell shared by the
  // sub-executors a field group or a list element runs in: ids have to be unique
  // across the request, not per executor, or a client cannot join a `pending`
  // entry to its `incremental` result.
  ids : Array[Int32]
}
