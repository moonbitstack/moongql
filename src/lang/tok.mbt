///|
/// Decode one escape sequence (the leading backslash already consumed) into `sb`.
fn Lexer::read_escape(
  self : Lexer,
  sb : StringBuilder,
  line : Int32,
  col : Int32,
) -> Unit raise Refused {
  match self.peek() {
    Some('"') => {
      self.advance() |> ignore
      sb.write_char('"')
    }
    Some('\\') => {
      self.advance() |> ignore
      sb.write_char('\\')
    }
    Some('/') => {
      self.advance() |> ignore
      sb.write_char('/')
    }
    Some('b') => {
      self.advance() |> ignore
      sb.write_char('\u{08}')
    }
    Some('f') => {
      self.advance() |> ignore
      sb.write_char('\u{0C}')
    }
    Some('n') => {
      self.advance() |> ignore
      sb.write_char('\n')
    }
    Some('r') => {
      self.advance() |> ignore
      sb.write_char('\r')
    }
    Some('t') => {
      self.advance() |> ignore
      sb.write_char('\t')
    }
    Some('u') => {
      self.advance() |> ignore
      self.read_unicode_escape(sb, line, col)
    }
    _ => raise BadString({ line, col, }, "invalid escape sequence")
  }
}

///|
/// Decode a `\uXXXX` (fixed 4 hex) or `\u{X...}` (variable, October-2021) escape.
fn Lexer::read_unicode_escape(
  self : Lexer,
  sb : StringBuilder,
  line : Int32,
  col : Int32,
) -> Unit raise Refused {
  if self.peek() is Some('{') {
    self.advance() |> ignore
    let mut code = 0
    let mut count = 0
    for ;; {
      match self.peek() {
        Some('}') => {
          self.advance() |> ignore
          break
        }
        Some(c) =>
          match hex_value(c) {
            Some(v) => {
              code = code * 16 + v
              count = count + 1
              self.advance() |> ignore
            }
            None => raise BadString({ line, col, }, "invalid unicode escape")
          }
        None => raise BadString({ line, col, }, "invalid unicode escape")
      }
    }
    if count == 0 {
      raise BadString({ line, col, }, "invalid unicode escape")
    }
    self.emit_code_point(sb, code, line, col)
  } else {
    let mut code = 0
    for _ in 0..<4 {
      match self.peek() {
        Some(c) =>
          match hex_value(c) {
            Some(v) => {
              code = code * 16 + v
              self.advance() |> ignore
            }
            None => raise BadString({ line, col, }, "invalid unicode escape")
          }
        None => raise BadString({ line, col, }, "invalid unicode escape")
      }
    }
    self.emit_code_point(sb, code, line, col)
  }
}

///|
/// Append the Unicode scalar for `code` to `sb`, rejecting out-of-range values.
fn Lexer::emit_code_point(
  self : Lexer,
  sb : StringBuilder,
  code : Int32,
  line : Int32,
  col : Int32,
) -> Unit raise Refused {
  ignore(self)
  match Int32::to_char(code) {
    Some(c) => sb.write_char(c)
    None => raise BadString({ line, col, }, "invalid unicode code point")
  }
}

///|
/// Read a `"""..."""` block string, honouring the `\"""` escape and applying the
/// spec's block-string dedent (`BlockStringValue`). The cursor is on the first
/// of the three opening quotes.
fn Lexer::read_block_string(
  self : Lexer,
  line : Int32,
  col : Int32,
) -> Token raise Refused {
  self.advance() |> ignore
  self.advance() |> ignore
  self.advance() |> ignore
  let raw = StringBuilder()
  for ;; {
    match self.peek() {
      None => raise BadString({ line, col, }, "unterminated block string")
      Some('"') =>
        if self.peek_at(1) is Some('"') && self.peek_at(2) is Some('"') {
          self.advance() |> ignore
          self.advance() |> ignore
          self.advance() |> ignore
          break
        } else {
          raw.write_char(self.advance())
        }
      Some('\\') =>
        // `\"""` escapes an inner triple-quote; any other backslash is literal.
        if self.peek_at(1) is Some('"') &&
          self.peek_at(2) is Some('"') &&
          self.peek_at(3) is Some('"') {
          self.advance() |> ignore
          raw.write_char(self.advance())
          raw.write_char(self.advance())
          raw.write_char(self.advance())
        } else {
          raw.write_char(self.advance())
        }
      Some(_) => raw.write_char(self.advance())
    }
  }
  {
    kind: BlockStringVal,
    value: dedent_block_string(raw.to_string()),
    line,
    col,
  }
}

///|
/// Split a string on line terminators (`\n`, `\r`, `\r\n`) into lines.
fn split_lines(s : String) -> Array[String] {
  let lines = []
  let cur = StringBuilder()
  let chars = []
  for c in s {
    chars.push(c)
  }
  let mut i = 0
  while i < chars.length() {
    let c = chars[i]
    if c == '\n' {
      lines.push(cur.to_string())
      cur.reset()
      i = i + 1
    } else if c == '\r' {
      lines.push(cur.to_string())
      cur.reset()
      if i + 1 < chars.length() && chars[i + 1] == '\n' {
        i = i + 2
      } else {
        i = i + 1
      }
    } else {
      cur.write_char(c)
      i = i + 1
    }
  }
  lines.push(cur.to_string())
  lines
}

///|
/// The number of leading space/tab characters in `line`.
fn leading_whitespace(line : String) -> Int32 {
  let mut n = 0
  for c in line {
    if c == ' ' || c == '\t' {
      n = n + 1
    } else {
      break
    }
  }
  n
}

///|
/// Whether `line` is only whitespace.
fn is_blank(line : String) -> Bool {
  leading_whitespace(line) == line.length()
}

///|
/// Drop the first `n` characters of `s` (used to strip common indentation).
fn drop_prefix(s : String, n : Int32) -> String {
  if n >= s.length() {
    ""
  } else {
    s[n:].to_owned()
  }
}

///|
/// Apply the GraphQL `BlockStringValue` algorithm: compute the common indent of
/// all lines after the first, strip it, then drop leading and trailing blank
/// lines, joining with `\n`.
fn dedent_block_string(raw : String) -> String {
  let lines = split_lines(raw)
  let mut common : Int32? = None
  for i, line in lines {
    if i == 0 {
      continue
    }
    let indent = leading_whitespace(line)
    if indent < line.length() {
      match common {
        None => common = Some(indent)
        Some(c) => if indent < c { common = Some(indent) }
      }
    }
  }
  let stripped = []
  for i, line in lines {
    if i == 0 {
      stripped.push(line)
    } else {
      match common {
        Some(c) => stripped.push(drop_prefix(line, c))
        None => stripped.push(line)
      }
    }
  }
  // Trim leading and trailing blank lines.
  let mut start = 0
  let mut end = stripped.length()
  while start < end && is_blank(stripped[start]) {
    start = start + 1
  }
  while end > start && is_blank(stripped[end - 1]) {
    end = end - 1
  }
  let sb = StringBuilder()
  for i = start; i < end; i = i + 1 {
    if i > start {
      sb.write_char('\n')
    }
    sb.write_string(stripped[i])
  }
  sb.to_string()
}

///|
/// Produce the next token, skipping ignored tokens first. Returns an `Eof` token
/// at end of input.
fn Lexer::next_token(self : Lexer) -> Token raise Refused {
  self.skip_ignored()
  let line = self.line
  let col = self.col
  match self.peek() {
    None => { kind: Eof, value: "", line, col, }
    Some(c) =>
      if is_name_start(c) {
        self.read_name(line, col)
      } else if is_digit(c) || c == '-' {
        self.read_number(line, col)
      } else if c == '"' {
        if self.peek_at(1) is Some('"') && self.peek_at(2) is Some('"') {
          self.read_block_string(line, col)
        } else {
          self.read_string(line, col)
        }
      } else {
        self.read_punctuator(line, col)
      }
  }
}

///|
/// Read a single-character punctuator or the three-character `...` spread.
fn Lexer::read_punctuator(
  self : Lexer,
  line : Int32,
  col : Int32,
) -> Token raise Refused {
  let c = self.advance()
  let kind = match c {
    '!' => Bang
    '$' => Dollar
    '&' => Amp
    '(' => ParenL
    ')' => ParenR
    ':' => Colon
    '=' => Equals
    '@' => At
    '[' => BracketL
    ']' => BracketR
    '{' => BraceL
    '}' => BraceR
    '|' => Pipe
    '.' => {
      if self.peek() is Some('.') && self.peek_at(1) is Some('.') {
        self.advance() |> ignore
        self.advance() |> ignore
        return { kind: Spread, value: "...", line, col, }
      }
      raise Unexpected({ line, col, }, "unexpected character '.'")
    }
    _ =>
      raise Unexpected(
        { line, col, },
        "unexpected character '" + c.to_string() + "'",
      )
  }
  { kind, value: "", line, col, }
}

///|
/// Tokenize an entire source string into a token array ending with `Eof`.
/// Primarily for tests and tooling; the parser pulls tokens on demand.
pub fn tokenize(src : String) -> Array[Token] raise Refused {
  let lex = Lexer::new(src)
  let out = []
  for ;; {
    let t = lex.next_token()
    out.push(t)
    if t.kind is Eof {
      break
    }
  }
  out
}

///|
pub extend Refused with Show::{output}

///|
pub extend TokenKind with Eq::{not_equal, equal}
