///|
/// The GraphQL executable-document AST, transliterated from the node types
/// `graphql-core` (strawberry's parser) produces: a `Document` is a list of
/// executable `Definition`s (operations and named fragments). These nodes are
/// pure data — the parser fills them and `to_query` prints them back to a
/// canonical GraphQL string, so a parse→print round-trip is testable.

///|
/// The 1-based line and column of a node's first token. Every node an error can
/// point back at carries one, so a validation or field error can answer with the
/// `locations` entry the spec requires (§7.1.2).
#derive(Eq)
pub(all) struct Pos {
  line : Int32
  col : Int32
}

///|
/// A parsed GraphQL document: an ordered list of executable definitions.
pub(all) struct Document {
  definitions : Array[Definition]
}

///|
/// A top-level executable definition: an operation or a named fragment. A
/// document may also carry type-system definitions, which are read so that the
/// document can be told they are not executable (§5.1.1) rather than failing to
/// parse; `TypeSystemDef` is that third case.
pub(all) enum Definition {
  OperationDef(OperationDefinition)
  FragmentDef(FragmentDefinition)
  TypeSystemDef(TypeSystemDefinition)
}

///|
/// A type-system definition standing in a document: `type`, `interface`, `union`,
/// `enum`, `input`, `scalar`, `schema`, `directive`, or `extend` of any of them.
/// Only its header is kept — the keyword, the name it defines, and where it
/// starts — because a document that holds one is not executable and nothing
/// downstream resolves against it. `keyword` is the word as written (`extend`
/// included), `name` the type or directive it defines (`""` for a `schema` block),
/// and `kind` the kind word after `extend` (`""` otherwise).
pub(all) struct TypeSystemDefinition {
  keyword : String
  kind : String
  name : String
  pos : Pos
}

///|
/// Which kind of operation a definition describes.
#derive(Eq)
pub(all) enum OperationType {
  Query
  Mutation
  Subscription
}

///|
/// An operation: its type, an optional name, variable definitions, directives
/// and a selection set. The anonymous `{ ... }` query shorthand parses to an
/// `OperationDefinition` with `operation = Query` and `name = None`.
pub(all) struct OperationDefinition {
  operation : OperationType
  name : String?
  variable_definitions : Array[VariableDefinition]
  directives : Array[Directive]
  selection_set : Array[Selection]
  pos : Pos
}

///|
/// A variable declaration in an operation's `(...)` list: `$name: Type = default`
/// with optional default value and directives.
pub(all) struct VariableDefinition {
  variable : String
  typ : TypeRef
  default_value : Value?
  directives : Array[Directive]
  pos : Pos
}

///|
/// A type reference as it appears in the query grammar: a named type, a list
/// wrapper `[T]`, or a non-null wrapper `T!`. Distinct from the schema builder's
/// `GqlType` (which carries a `Scalar` sugar the parser never sees).
#derive(Eq)
pub(all) enum TypeRef {
  NamedType(String)
  ListType(TypeRef)
  NonNullType(TypeRef)
}

///|
/// A named fragment definition: `fragment Name on Type @dir { selection }`.
pub(all) struct FragmentDefinition {
  name : String
  type_condition : String
  directives : Array[Directive]
  selection_set : Array[Selection]
  pos : Pos
}

///|
/// One entry in a selection set: a field, a `...Name` fragment spread, or an
/// inline `... on Type { ... }` fragment.
pub(all) enum Selection {
  FieldSel(QueryField)
  FragmentSpreadSel(String, Array[Directive], Pos)
  InlineFragmentSel(String?, Array[Directive], Array[Selection], Pos)
}

///|
/// A queried field: an optional alias, the field name, arguments, directives and
/// an optional nested selection set. Prints as `alias: name(args) @dir { ... }`.
pub(all) struct QueryField {
  alias_ : String?
  name : String
  arguments : Array[Argument]
  directives : Array[Directive]
  selection_set : Array[Selection]
  pos : Pos
}

///|
/// A `name: value` argument on a field or directive.
pub(all) struct Argument {
  name : String
  value : Value
  pos : Pos
}

///|
/// A directive application: `@name(args)`.
pub(all) struct Directive {
  name : String
  arguments : Array[Argument]
  pos : Pos
}

///|
/// A GraphQL input value. Numeric and string literals keep their source text
/// (matching `graphql-core`, whose `IntValueNode.value` etc. are strings), so no
/// lossy numeric round-trip is baked into the AST. `StringValue`'s second field
/// is the block-string flag.
pub(all) enum Value {
  Variable(String)
  IntValue(String)
  FloatValue(String)
  StringValue(String, Bool)
  BooleanValue(Bool)
  NullValue
  EnumValue(String)
  ListValue(Array[Value])
  ObjectValue(Array[(String, Value)])
}
