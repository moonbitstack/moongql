// `#gql.sdl`: the schema written first, in SDL, and everything around it generated.
//
// An object type's scalar and enum fields become a struct, and every other field becomes a
// `declare fn` for the user to fill in: root fields, fields with arguments and fields of an
// object type. The compiler then names whatever is missing. A struct the package declares
// itself takes the place of the generated one, which is where a value keeps what the schema
// does not show, such as the id behind a relation.

///|
let sdl_spec : @attr.Spec = @attr.Spec::new("gql.sdl").optional("file", Str)

///|
/// Schema text, and the expression that gives it to the generated code.
priv struct Source {
  text : String
  expr : String
  where_ : String
}

///|
/// The value of a `#|` string, which is the literal a schema is written in.
fn literal(expr : @syntax.Expr) -> String? {
  guard expr is MultilineString(elems~, ..) else { return None }
  let lines = []
  for elem in elems {
    guard elem is String(line) else { return None }
    lines.push(line)
  }
  Some(lines.join("\n"))
}

///|
/// The `#gql.sdl` among `attrs`.
fn sdl_attr(
  attrs : @list.List[@attribute.Attribute],
  file : String,
) -> @attribute.Attribute? raise {
  ignore(gql_attrs(attrs, file))
  for attr in @attr.under(attrs, "gql") {
    if @attr.name_of(attr) == Some("gql.sdl") {
      return Some(attr)
    }
  }
  None
}

///|
/// `path` beside the source file `file`.
fn beside(file : String, path : String) -> String {
  let cut = match (file.rev_find("/"), file.rev_find("\\")) {
    (Some(a), Some(b)) => Some(if a > b { a } else { b })
    (Some(a), None) | (None, Some(a)) => Some(a)
    (None, None) => None
  }
  match cut {
    Some(at) => file.exact_view(end=at + 1).to_owned() + path
    None => path
  }
}

///|
/// `text` with `\n` line endings: a checkout may turn the file's into `\r\n`, and the same schema
/// has to generate the same bytes on every system.
fn line_feeds(text : String) -> String {
  text.replace_all(old="\r\n", new="\n")
}

///|
/// The body of a `declare fn` that `#gql.sdl(file=...)` gives its text through, and the source.
fn file_source(
  attr : @attribute.Attribute,
  name : String,
  raw : @syntax.Impl,
  file : String,
  impls : Array[String],
) -> Source raise {
  let where_ = at(attr, file)
  guard sdl_spec.bind(attr).str("file") is Some(path) else {
    fail("\{where_}: `#gql.sdl` on a function names its `file`")
  }
  guard raw is TopFuncDef(decl_body=DeclNone, ..) else {
    fail("\{where_}: `#gql.sdl` goes on a `declare fn`, which it gives a body")
  }
  let text = line_feeds(
    @fs.read_file_to_string(beside(file, path)) catch {
      _ => fail("\{where_}: cannot read `\{path}`")
    },
  )
  impls.push("fn \{name}() -> String {\n  \{quoted(text)}\n}")
  { text, expr: "\{name}()", where_, }
}

///|
/// Every piece of schema text in the package.
fn sdl_sources(
  decls : Array[@gen.Decl],
  impls : Array[String],
) -> Array[Source] raise {
  let found = []
  for decl in decls {
    match decl {
      Other(file~, raw=TopLetDef(binder~, expr~, attrs~, ..), ..) =>
        if sdl_attr(attrs, file) is Some(attr) {
          let where_ = at(attr, file)
          if sdl_spec.bind(attr).str("file") is Some(_) {
            fail(
              "\{where_}: a `let` holds the text itself; `file` goes on a `declare fn`",
            )
          }
          guard literal(expr) is Some(text) else {
            fail("\{where_}: `#gql.sdl` reads a `#|` string")
          }
          found.push({ text, expr: binder.name, where_, })
        }
      Func(name~, attrs~, file~, raw~, ..) =>
        if sdl_attr(attrs, file) is Some(attr) {
          found.push(file_source(attr, name, raw, file, impls))
        }
      _ => ()
    }
  }
  found
}

///|
/// `gqlName` as a MoonBit identifier.
fn snake(name : String) -> String {
  let out = StringBuilder()
  for c in name {
    if c >= 'A' && c <= 'Z' {
      if !out.is_empty() {
        out.write_char('_')
      }
      out.write_char(c.to_ascii_lowercase())
    } else {
      out.write_char(c)
    }
  }
  let text = out.to_string()
  if reserved.contains(text) {
    text + "_"
  } else {
    text
  }
}

///|
/// The words a field may be called in GraphQL and an identifier may not in MoonBit.
let reserved : Array[String] = [
  "abstract", "alias", "and", "anyframe", "anytype", "as", "asm", "assert", "async",
  "atomic", "await", "break", "catch", "comptime", "const", "constructor", "continue",
  "declare", "defer", "derive", "do", "dyn", "dynclass", "dynobj", "else", "enum",
  "export", "extern", "false", "final", "finally", "fn", "for", "guard", "if", "impl",
  "import", "in", "include", "is", "lazy", "let", "local", "loop", "macro", "match",
  "member", "method", "module", "move", "mut", "namespace", "noasync", "noraise",
  "opaque", "orelse", "override", "package", "priv", "protected", "pub", "raise",
  "ref", "resume", "return", "sealed", "self", "static", "struct", "suberror", "super",
  "test", "threadlocal", "throw", "trait", "true", "try", "type", "typealias", "typeof",
  "unreachable", "unsafe", "use", "using", "var", "virtual", "void", "volatile",
  "where", "while", "with", "yield",
]

///|
/// The MoonBit type of a GraphQL type; `Json` for a custom scalar, whose shape is the user's.
fn moon_type(schema : @schema.Schema, ty : @schema.GqlType) -> String {
  let bare = (ty : @schema.GqlType) => {
    match ty {
      ListOf(inner) => "Array[\{moon_type(schema, inner)}]"
      Scalar("String" | "ID") => "String"
      Scalar("Int") => "Int32"
      Scalar("Int64") => "Int64"
      Scalar("Float") => "Double"
      Scalar("Boolean") => "Bool"
      Scalar(_) => "Json"
      Named(name) =>
        if schema.scalar_by_name(name) is Some(_) {
          "Json"
        } else {
          name
        }
      NonNull(inner) => moon_type(schema, inner)
    }
  }
  match ty {
    NonNull(inner) => bare(inner)
    other => bare(other) + "?"
  }
}
