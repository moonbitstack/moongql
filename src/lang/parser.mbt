///|
/// A recursive-descent GraphQL parser producing an executable `Document` AST. It
/// implements the executable half of the GraphQL grammar — operations
/// (query/mutation/subscription and the `{ ... }` shorthand), selection sets,
/// fields with aliases/arguments/directives, variable definitions with default
/// values, named and inline fragments, and directives — matching what
/// `graphql-core` (strawberry's parser) produces. Type-system (SDL) definitions
/// are handled by the code-first schema builder in `schema.mbt`.

///|
/// The parser holds a lexer and a one-token lookahead (`current`).
priv struct Parser {
  lexer : Lexer
  mut current : Token
}

///|
/// Create a parser over `source`, priming the first token.
fn Parser::new(source : String) -> Parser raise Refused {
  let lexer = Lexer::new(source)
  let current = lexer.next_token()
  { lexer, current, }
}

///|
/// Consume and return the current token, advancing to the next.
fn Parser::advance(self : Parser) -> Token raise Refused {
  let tok = self.current
  self.current = self.lexer.next_token()
  tok
}

///|
/// Whether the current token has kind `k`.
fn Parser::at(self : Parser, k : TokenKind) -> Bool {
  self.current.kind == k
}

///|
/// Whether the current token is a `Name` with text `s` (a keyword check).
fn Parser::at_keyword(self : Parser, s : String) -> Bool {
  self.current.kind is Name && self.current.value == s
}

///|
/// A human-readable description of a token kind, for error messages.
fn token_desc(k : TokenKind) -> String {
  match k {
    Name => "a name"
    IntVal => "an int value"
    FloatVal => "a float value"
    StringVal => "a string value"
    BlockStringVal => "a block string"
    Bang => "'!'"
    Dollar => "'$'"
    Amp => "'&'"
    ParenL => "'('"
    ParenR => "')'"
    Spread => "'...'"
    Colon => "':'"
    Equals => "'='"
    At => "'@'"
    BracketL => "'['"
    BracketR => "']'"
    BraceL => "'{'"
    BraceR => "'}'"
    Pipe => "'|'"
    Eof => "<eof>"
  }
}

///|
/// A short description of the current token, for "found X" diagnostics.
fn Parser::current_desc(self : Parser) -> String {
  match self.current.kind {
    Name => "name '" + self.current.value + "'"
    IntVal | FloatVal => "value '" + self.current.value + "'"
    StringVal | BlockStringVal => "a string"
    other => token_desc(other)
  }
}

///|
/// The current token's position, taken before the token is consumed so a node
/// records where it starts.
fn Parser::pos(self : Parser) -> Pos {
  { line: self.current.line, col: self.current.col, }
}

///|
/// Raise a syntax error at the current token's position (expression position:
/// the polymorphic return lets it stand in for any value).
fn[T] Parser::fail(self : Parser, msg : String) -> T raise Refused {
  raise self.refuse(msg)
}

///|
/// The fault `msg` at the current token: running out of input is a different
/// kind of fault from a token that is present but cannot be used, and the two
/// are worth telling apart when a caller reports them.
fn Parser::refuse(self : Parser, msg : String) -> Refused {
  let at = { line: self.current.line, col: self.current.col, }
  if self.current.kind is Eof {
    Truncated(at, msg)
  } else {
    Unexpected(at, msg)
  }
}

///|
/// Raise a syntax error at the current token's position (statement position).
fn Parser::err(self : Parser, msg : String) -> Unit raise Refused {
  raise self.refuse(msg)
}

///|
/// Consume a token of kind `k`, or raise "expected ..., found ...".
fn Parser::expect(self : Parser, k : TokenKind) -> Token raise Refused {
  if self.at(k) {
    self.advance()
  } else {
    self.fail("expected " + token_desc(k) + ", found " + self.current_desc())
  }
}

///|
/// Consume the current `Name` token and return its text, or raise.
fn Parser::expect_name(self : Parser) -> String raise Refused {
  self.expect(Name).value
}

///|
/// Consume a `Name` token equal to the keyword `kw`, or raise.
fn Parser::expect_keyword(self : Parser, kw : String) -> Unit raise Refused {
  if self.at_keyword(kw) {
    self.advance() |> ignore
  } else {
    self.fail("expected '" + kw + "', found " + self.current_desc())
  }
}

///|
/// Parse a complete document: a sequence of executable definitions up to `Eof`.
fn Parser::parse_document(self : Parser) -> Document raise Refused {
  let definitions = []
  while !self.at(Eof) {
    definitions.push(self.parse_definition())
  }
  if definitions.length() == 0 {
    self.err("expected at least one definition")
  }
  { definitions, }
}

///|
/// Parse one top-level definition: an operation (long form or `{ ... }`
/// shorthand), a fragment definition, or a type-system definition the document
/// reader keeps only so that validation can reject it.
fn Parser::parse_definition(self : Parser) -> Definition raise Refused {
  if self.at(BraceL) {
    return OperationDef(self.parse_operation())
  }
  if self.at_keyword("query") ||
    self.at_keyword("mutation") ||
    self.at_keyword("subscription") {
    return OperationDef(self.parse_operation())
  }
  if self.at_keyword("fragment") {
    return FragmentDef(self.parse_fragment())
  }
  // A description belongs to the definition under it, so it is part of where the
  // definition starts — and a top-level string can only introduce SDL.
  if self.at(StringVal) || self.at(BlockStringVal) {
    let pos = self.pos()
    ignore(self.advance())
    if self.at(Name) && is_type_system_keyword(self.current.value) {
      let t = self.parse_type_system_definition()
      return TypeSystemDef({
        keyword: t.keyword,
        kind: t.kind,
        name: t.name,
        pos,
      })
    }
    self.fail(
      "expected a type system definition after a description, found " +
      self.current_desc(),
    )
  }
  if self.at(Name) && is_type_system_keyword(self.current.value) {
    return TypeSystemDef(self.parse_type_system_definition())
  }
  self.fail(
    "expected 'query', 'mutation', 'subscription', 'fragment' or '{', found " +
    self.current_desc(),
  )
}
