///|
/// Apollo Federation subgraph support (federation v1). A subgraph exposes three
/// things a gateway relies on: the `_service { sdl }` field returning the
/// subgraph's SDL with its federation directives, the `_entities(representations)`
/// resolver that turns a `{ __typename, <key fields> }` reference back into a full
/// object, and the `@key` / `@external` directives (plus `extend type` for a type
/// this subgraph does not own) that mark which types are entities and which fields
/// live elsewhere.
///
/// A `Federation` records the entity types and their reference resolvers; `apply`
/// installs the federation machinery onto a schema and its resolver map — the
/// `_Service` type, the `_Any` scalar, the `_Entity` union, and the two root
/// fields — so the ordinary executor runs a federated query with no special
/// casing.

///|
/// The reference resolver for an entity type: given a representation (a JSON
/// object carrying `__typename` and the entity's key fields) and the request
/// context, return the fully resolved entity as JSON. This is the subgraph's
/// answer to "you have a key, give me the object" — Apollo's `__resolveReference`.
pub type EntityResolver = (Json, Json) -> Json raise @exec.FieldError

///|
/// One federated entity: its type `name`, the `key` field set (`@key(fields:)`),
/// whether the subgraph only `extends` a type it does not own, the names of its
/// `external` fields (`@external`, owned by another subgraph), and the reference
/// resolver that materialises it from a representation.
pub(all) struct EntityDef {
  name : String
  key : String
  extends : Bool
  external : Array[String]
  resolve : EntityResolver
}

///|
/// The federation configuration for a subgraph: the set of entity types it
/// contributes, whether it is a Federation **v2** subgraph (which opts in with an
/// `@link` to the federation spec and unlocks `@shareable` / `@inaccessible` /
/// `@override` / `@tag`), and the type- and field-level federation directives it
/// declares. Build it with `new`, register entities with `entity`, mark fields
/// with `shareable` / `inaccessible` / `override_` / `requires` / `provides` /
/// `tag`, then `apply` it to a schema and resolver map.
pub struct Federation {
  entities : Array[EntityDef]
  v2 : Bool
  field_dirs : Array[(String, String, @schema.AppliedDirective)]
  type_dirs : Array[(String, @schema.AppliedDirective)]
}

///|
/// An empty federation config. Pass `v2=true` for a Federation v2 subgraph, whose
/// SDL opens with `extend schema @link(...)` importing the federation spec and
/// which may use the v2-only directives (`@shareable`, `@inaccessible`,
/// `@override`).
pub fn Federation::new(v2~ : Bool = false) -> Federation {
  { entities: [], v2, field_dirs: [], type_dirs: [], }
}

///|
/// The v2 `@link` onto the federation spec that heads a v2 subgraph's SDL, listing
/// the directive names the subgraph imports.
fn federation_link_directive() -> @schema.AppliedDirective {
  let imports : Array[Json] = [
    Json("@key"),
    Json("@shareable"),
    Json("@inaccessible"),
    Json("@override"),
    Json("@external"),
    Json("@requires"),
    Json("@provides"),
    Json("@tag"),
    Json("@extends"),
  ]
  @schema.AppliedDirective::new("link", args=[
    ("url", Json("https://specs.apollo.dev/federation/v2.3")),
    ("import", Json(imports)),
  ])
}

///|
/// Mark `type_name.field_name` `@shareable` — resolvable by more than one subgraph
/// (v2). Without it, a non-key field must be owned by exactly one subgraph.
pub fn Federation::shareable(
  self : Federation,
  type_name : String,
  field_name : String,
) -> Unit {
  self.field_dirs.push(
    (type_name, field_name, @schema.AppliedDirective::new("shareable")),
  )
}

///|
/// Mark `type_name.field_name` `@inaccessible` (v2) — present in this subgraph but
/// omitted from the composed public schema, and hidden from introspection.
pub fn Federation::inaccessible(
  self : Federation,
  type_name : String,
  field_name : String,
) -> Unit {
  self.field_dirs.push(
    (type_name, field_name, @schema.AppliedDirective::new("inaccessible")),
  )
}

///|
/// Declare that `type_name.field_name` is `@override`-taken from the subgraph
/// `from` (v2) — this subgraph now resolves the field the other used to own.
pub fn Federation::override_(
  self : Federation,
  type_name : String,
  field_name : String,
  from~ : String,
) -> Unit {
  self.field_dirs.push(
    (
      type_name,
      field_name,
      @schema.AppliedDirective::new("override", args=[("from", Json(from))]),
    ),
  )
}

///|
/// Declare that resolving `type_name.field_name` `@requires` the named external
/// key fields (`"weight size"`), which the gateway then includes in the entity
/// representation the `_entities` resolver receives.
pub fn Federation::requires(
  self : Federation,
  type_name : String,
  field_name : String,
  fields~ : String,
) -> Unit {
  self.field_dirs.push(
    (
      type_name,
      field_name,
      @schema.AppliedDirective::new("requires", args=[("fields", Json(fields))]),
    ),
  )
}

///|
/// Declare that resolving `type_name.field_name` `@provides` the named fields of
/// the returned entity, so the gateway can skip a round trip for them.
pub fn Federation::provides(
  self : Federation,
  type_name : String,
  field_name : String,
  fields~ : String,
) -> Unit {
  self.field_dirs.push(
    (
      type_name,
      field_name,
      @schema.AppliedDirective::new("provides", args=[("fields", Json(fields))]),
    ),
  )
}

///|
/// Mark the type `type_name` `@tag(name: tag_name)` (v2) — a label the router can
/// filter or route by. `@tag` is repeatable, so a type may carry several.
pub fn Federation::tag(
  self : Federation,
  type_name : String,
  name~ : String,
) -> Unit {
  self.type_dirs.push(
    (
      type_name,
      @schema.AppliedDirective::new("tag", args=[("name", Json(name))]),
    ),
  )
}

///|
/// Mark `type_name.field_name` `@tag(name: tag_name)` (v2), repeatable like the
/// type-level form.
pub fn Federation::tag_field(
  self : Federation,
  type_name : String,
  field_name : String,
  name~ : String,
) -> Unit {
  self.field_dirs.push(
    (
      type_name,
      field_name,
      @schema.AppliedDirective::new("tag", args=[("name", Json(name))]),
    ),
  )
}
