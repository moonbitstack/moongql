///|
/// The other half of SDL printing: read a type-system document back into a
/// `Schema`, so that `Schema::of_sdl(s.to_sdl())` describes the schema it was
/// printed from. The reader shares the lexer with executable documents — the
/// type system is a superset of the same grammar — and reports a bad document
/// as the same `Refused` (with its line and column) that `parse` does.
///
/// It reads everything `to_sdl` writes: the `schema { ... }` block and its
/// directives, directive definitions, `type` / `input` / `interface` /
/// `enum` / `union` / `scalar` definitions, descriptions, `implements`,
/// argument default values, `@deprecated(reason:)` and applied directives.
/// What it cannot recover from a printed document — a custom scalar's
/// `serialize` / `parse_value` hooks, and a directive's `on_field` hook — comes
/// back as the identity, since those are MoonBit functions and not SDL.

///|
/// A cursor over the token stream the lexer produced.
priv struct SdlCursor {
  tokens : Array[@lang.Token]
  mut pos : Int32
}

///|
/// Tokenise `text` and stand at its first token.
fn SdlCursor::of(text : String) -> SdlCursor raise @lang.Refused {
  { tokens: @lang.tokenize(text), pos: 0, }
}

///|
/// The token at the cursor. The lexer always ends with an `Eof`, so there is
/// always one.
fn SdlCursor::peek(self : SdlCursor) -> @lang.Token {
  self.tokens[self.pos]
}

///|
/// Consume the token at the cursor and return it. `Eof` is never consumed, so a
/// reader that runs off the end sees it forever rather than overrunning.
fn SdlCursor::bump(self : SdlCursor) -> @lang.Token {
  let t = self.tokens[self.pos]
  if !(t.kind == @lang.Eof) {
    self.pos = self.pos + 1
  }
  t
}

///|
/// Whether the token at the cursor is `kind`.
fn SdlCursor::at(self : SdlCursor, kind : @lang.TokenKind) -> Bool {
  self.peek().kind == kind
}

///|
/// Whether the reader should keep taking elements: until `kind` closes the list,
/// or until the document ends (which the following `take` turns into an error).
fn SdlCursor::until(self : SdlCursor, kind : @lang.TokenKind) -> Bool {
  !(self.at(kind) || self.at(@lang.Eof))
}

///|
/// Consume the token at the cursor, or report what was expected there.
fn SdlCursor::take(
  self : SdlCursor,
  kind : @lang.TokenKind,
  what : String,
) -> @lang.Token raise @lang.Refused {
  let t = self.peek()
  if !(t.kind == kind) {
    raise @lang.refused("expected " + what, { line: t.line, col: t.col, })
  }
  self.bump()
}

///|
/// Consume a `Name` and return its text, or report what was expected there.
fn SdlCursor::name(
  self : SdlCursor,
  what : String,
) -> String raise @lang.Refused {
  let t = self.take(@lang.Name, what)
  t.value
}

///|
/// Consume the keyword `word` if it is next, answering whether it was there.
fn SdlCursor::word(self : SdlCursor, word : String) -> Bool {
  let t = self.peek()
  if t.kind == @lang.Name && t.value == word {
    self.bump() |> ignore
    true
  } else {
    false
  }
}

///|
/// Consume a description — a string or block-string literal immediately before
/// the element it describes — or answer `None`. An empty description is no
/// description, which is how introspection reports one too.
fn SdlCursor::description(self : SdlCursor) -> String? {
  let t = self.peek()
  if t.kind == @lang.StringVal || t.kind == @lang.BlockStringVal {
    self.bump() |> ignore
    if t.value == "" {
      None
    } else {
      Some(t.value)
    }
  } else {
    None
  }
}

///|
/// Consume a constant value — a literal, an enum name, a list or an object —
/// as the JSON an `AppliedDirective` argument or an argument default carries.
/// An enum value is kept as its name, which is what `json_to_gql_literal`
/// prints back.
fn SdlCursor::value(self : SdlCursor) -> Json raise @lang.Refused {
  let t = self.bump()
  match t.kind {
    @lang.IntVal | @lang.FloatVal =>
      @moonjson.loads(t.value, flavor=@moonjson.strict) catch {
        _ => Json::null()
      }
    @lang.StringVal | @lang.BlockStringVal => Json(t.value)
    @lang.Name =>
      match t.value {
        "true" => Json(true)
        "false" => Json(false)
        "null" => Json::null()
        _ => Json(t.value)
      }
    @lang.BracketL => {
      let items : Array[Json] = []
      while self.until(@lang.BracketR) {
        items.push(self.value())
      }
      self.take(@lang.BracketR, "']' to close a list value") |> ignore
      Json(items)
    }
    @lang.BraceL => {
      let out : Map[String, Json] = Map([])
      while self.until(@lang.BraceR) {
        let k = self.name("an object field name")
        self.take(@lang.Colon, "':' before an object field value") |> ignore
        out[k] = self.value()
      }
      self.take(@lang.BraceR, "'}' to close an object value") |> ignore
      Json(out)
    }
    _ => raise @lang.refused("expected a value", { line: t.line, col: t.col, })
  }
}

///|
/// Consume a type reference — `Name`, `[T]`, and any number of `!` — as the
/// `GqlType` the schema builder speaks. A name that is one of the five built-in
/// scalars becomes a `Scalar`; every other name is a reference to a declared
/// type.
fn SdlCursor::type_ref(self : SdlCursor) -> GqlType raise @lang.Refused {
  let mut t = if self.at(@lang.BracketL) {
    self.bump() |> ignore
    let inner = self.type_ref()
    self.take(@lang.BracketR, "']' to close a list type") |> ignore
    ListOf(inner)
  } else {
    let n = self.name("a type name")
    if is_builtin_scalar(n) {
      Scalar(n)
    } else {
      Named(n)
    }
  }
  if self.at(@lang.Bang) {
    self.bump() |> ignore
    t = NonNull(t)
  }
  t
}

///|
/// Consume an argument list `(a: A = v, b: B)`: the declarations in order, plus
/// each defaulted argument's value keyed by name.
fn SdlCursor::arguments(
  self : SdlCursor,
) -> (Array[(String, GqlType)], Map[String, Json]) raise @lang.Refused {
  let args : Array[(String, GqlType)] = []
  let defaults : Map[String, Json] = Map([])
  self.take(@lang.ParenL, "'(' to open an argument list") |> ignore
  while self.until(@lang.ParenR) {
    self.description() |> ignore
    let n = self.name("an argument name")
    self.take(@lang.Colon, "':' before an argument type") |> ignore
    let t = self.type_ref()
    if self.at(@lang.Equals) {
      self.bump() |> ignore
      defaults[n] = self.value()
    }
    self.directives() |> ignore
    args.push((n, t))
  }
  self.take(@lang.ParenR, "')' to close an argument list") |> ignore
  (args, defaults)
}

///|
/// Consume a directive list `@a @b(x: 1)`, each with its constant arguments.
fn SdlCursor::directives(
  self : SdlCursor,
) -> Array[AppliedDirective] raise @lang.Refused {
  let out : Array[AppliedDirective] = []
  while self.at(@lang.At) {
    self.bump() |> ignore
    let name = self.name("a directive name")
    let args : Array[(String, Json)] = []
    if self.at(@lang.ParenL) {
      self.bump() |> ignore
      while self.until(@lang.ParenR) {
        let n = self.name("a directive argument name")
        self.take(@lang.Colon, "':' before a directive argument value")
        |> ignore
        args.push((n, self.value()))
      }
      self.take(@lang.ParenR, "')' to close a directive argument list")
      |> ignore
    }
    out.push(AppliedDirective::new(name, args~))
  }
  out
}

///|
/// The `reason:` of a `@deprecated`, or the reason the specification gives an
/// `@deprecated` that states none.
fn deprecated_reason_of(d : AppliedDirective) -> String {
  let mut reason = "No longer supported"
  for a in d.args {
    if a.0 == "reason" {
      match a.1 {
        String(s) => reason = s
        _ => ()
      }
    }
  }
  reason
}

///|
/// The `url:` of a `@specifiedBy`.
fn specified_url_of(d : AppliedDirective) -> String {
  let mut url = ""
  for a in d.args {
    if a.0 == "url" {
      match a.1 {
        String(s) => url = s
        _ => ()
      }
    }
  }
  url
}

///|
/// Consume one definition — the unit a type-system document is made of — and
/// record it on `schema`. `extend` is accepted and merges into the type of the
/// same name, which is how a federated subgraph's SDL reads back.
fn SdlCursor::definition(
  self : SdlCursor,
  schema : Schema,
) -> Unit raise @lang.Refused {
  let description = self.description()
  let extends = self.word("extend")
  let t = self.peek()
  if !(t.kind == @lang.Name) {
    raise @lang.refused("expected a type system definition", {
      line: t.line,
      col: t.col,
    })
  }
  match t.value {
    "schema" => {
      self.bump() |> ignore
      self.schema_def(schema)
    }
    "type" => {
      self.bump() |> ignore
      self.composite(schema, Object, description, extends)
    }
    "input" => {
      self.bump() |> ignore
      self.composite(schema, Input, description, extends)
    }
    "interface" => {
      self.bump() |> ignore
      self.composite(schema, Interface, description, extends)
    }
    "enum" => {
      self.bump() |> ignore
      self.enum_def(schema, description)
    }
    "union" => {
      self.bump() |> ignore
      self.union_def(schema, description)
    }
    "scalar" => {
      self.bump() |> ignore
      self.scalar_def(schema, description)
    }
    "directive" => {
      self.bump() |> ignore
      self.directive_def(schema, description)
    }
    _ =>
      raise @lang.refused(
        "expected a type system definition, got '\{t.value}'",
        { line: t.line, col: t.col, },
      )
  }
}
