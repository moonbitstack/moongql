///|
/// A hand-written GraphQL lexer over the source's Unicode scalars. It turns a
/// query string into the token stream defined by the GraphQL spec's lexical
/// grammar (§2 of the June-2018 / October-2021 spec): names, punctuators,
/// int/float/string values, with whitespace, commas, BOM and `#` comments
/// treated as ignored tokens. No dependency on `core/lexbuf` — pure logic that
/// runs on every backend.

///|
/// A syntax error raised by the lexer or parser, carrying the fault it found and
/// the 1-based line/column where the offending token starts. It is `pub(all)` so
/// that any stage reading GraphQL text — the SDL reader included — raises the
/// same error, with the same shape, as the parser.
///
/// The variant is the kind of fault, not the wording: a caller that wants to say
/// something about it in its own words matches the kind, while `message` keeps
/// the sentence the parser wrote, which is what a response carries.
pub(all) suberror Refused {
  Unexpected(Pos, String)
  Truncated(Pos, String)
  BadNumber(Pos, String)
  BadString(Pos, String)
  BadName(Pos, String)
}

///|
/// Where the fault is: the position of the token that could not be used.
pub fn Refused::at(self : Refused) -> Pos {
  match self {
    Unexpected(p, _)
    | Truncated(p, _)
    | BadNumber(p, _)
    | BadString(p, _)
    | BadName(p, _) => p
  }
}

///|
/// What went wrong, in the parser's words.
pub fn Refused::message(self : Refused) -> String {
  match self {
    Unexpected(_, m)
    | Truncated(_, m)
    | BadNumber(_, m)
    | BadString(_, m)
    | BadName(_, m) => m
  }
}

///|
/// Render a syntax error as `Syntax error at L:C: message`.
pub fn Refused::to_string(self : Refused) -> String {
  let at = self.at()
  "Syntax error at " +
  at.line.to_string() +
  ":" +
  at.col.to_string() +
  ": " +
  self.message()
}

///|
/// Prints the line and column the parse gave up at, which is the whole point of
/// hand-writing the parser.
pub impl Show for Refused with fn output(self, logger) {
  logger.write_string(self.to_string())
}

///|
/// The lexical category of a token. Value-bearing kinds (`Name`, `IntVal`,
/// `FloatVal`, `StringVal`, `BlockStringVal`) carry their text in `Token::value`.
#derive(Eq)
pub(all) enum TokenKind {
  Name
  IntVal
  FloatVal
  StringVal
  BlockStringVal
  Bang
  Dollar
  Amp
  ParenL
  ParenR
  Spread
  Colon
  Equals
  At
  BracketL
  BracketR
  BraceL
  BraceR
  Pipe
  Eof
}

///|
/// A lexical token: its kind, its text (for value-bearing kinds; unescaped for
/// strings), and the 1-based line/column of its first character.
pub(all) struct Token {
  kind : TokenKind
  value : String
  line : Int32
  col : Int32
}

///|
/// True for the first character of a `Name`: `_`, `A`-`Z` or `a`-`z`.
fn is_name_start(c : Char) -> Bool {
  c == '_' || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z')
}

///|
/// True for a continuation character of a `Name`: a name-start or a digit.
fn is_name_continue(c : Char) -> Bool {
  is_name_start(c) || (c >= '0' && c <= '9')
}

///|
/// True for an ASCII decimal digit.
fn is_digit(c : Char) -> Bool {
  c >= '0' && c <= '9'
}

///|
/// The value of a hex digit, or `None` if `c` is not `[0-9A-Fa-f]`.
fn hex_value(c : Char) -> Int32? {
  if c >= '0' && c <= '9' {
    Some(c.to_int() - '0'.to_int())
  } else if c >= 'a' && c <= 'f' {
    Some(c.to_int() - 'a'.to_int() + 10)
  } else if c >= 'A' && c <= 'F' {
    Some(c.to_int() - 'A'.to_int() + 10)
  } else {
    None
  }
}

///|
/// The GraphQL lexer: the source as an array of scalars plus a cursor and
/// 1-based line/column tracking for diagnostics.
priv struct Lexer {
  chars : Array[Char]
  mut pos : Int32
  mut line : Int32
  mut col : Int32
}

///|
/// Create a lexer positioned at the start of `src`.
fn Lexer::new(src : String) -> Lexer {
  let chars = []
  for c in src {
    chars.push(c)
  }
  { chars, pos: 0, line: 1, col: 1, }
}

///|
/// The character at the cursor, or `None` at end of input.
fn Lexer::peek(self : Lexer) -> Char? {
  if self.pos < self.chars.length() {
    Some(self.chars[self.pos])
  } else {
    None
  }
}

///|
/// The character `n` positions ahead, or `None` past the end.
fn Lexer::peek_at(self : Lexer, n : Int32) -> Char? {
  let i = self.pos + n
  if i < self.chars.length() {
    Some(self.chars[i])
  } else {
    None
  }
}
