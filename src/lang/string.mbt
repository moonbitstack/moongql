///|
/// Consume and return the character at the cursor, advancing line/column.
/// A `\r\n` pair is counted as a single line terminator.
fn Lexer::advance(self : Lexer) -> Char {
  let c = self.chars[self.pos]
  self.pos = self.pos + 1
  if c == '\n' {
    self.line = self.line + 1
    self.col = 1
  } else if c == '\r' {
    if self.pos < self.chars.length() && self.chars[self.pos] == '\n' {
      self.pos = self.pos + 1
    }
    self.line = self.line + 1
    self.col = 1
  } else {
    self.col = self.col + 1
  }
  c
}

///|
/// Skip ignored tokens: BOM, whitespace, line terminators, commas and `#`
/// comments (to end of line).
fn Lexer::skip_ignored(self : Lexer) -> Unit {
  for ;; {
    match self.peek() {
      Some('\u{FEFF}')
      | Some(' ')
      | Some('\t')
      | Some('\n')
      | Some('\r')
      | Some(',') => self.advance() |> ignore
      Some('#') =>
        for ;; {
          match self.peek() {
            Some('\n') | Some('\r') | None => break
            Some(_) => self.advance() |> ignore
          }
        }
      _ => break
    }
  }
}

///|
/// Read a `Name` token starting at the cursor (cursor is on a name-start char).
fn Lexer::read_name(self : Lexer, line : Int32, col : Int32) -> Token {
  let sb = StringBuilder()
  for ;; {
    match self.peek() {
      Some(c) =>
        if is_name_continue(c) {
          sb.write_char(self.advance())
        } else {
          break
        }
      None => break
    }
  }
  { kind: Name, value: sb.to_string(), line, col, }
}

///|
/// Read an `IntValue` or `FloatValue` starting at the cursor. Enforces the
/// spec's numeric shape: no leading zeros, at least one digit after `.`/`e`,
/// and no name-start/`.`/digit immediately trailing the number.
fn Lexer::read_number(
  self : Lexer,
  line : Int32,
  col : Int32,
) -> Token raise Refused {
  let sb = StringBuilder()
  let mut is_float = false
  if self.peek() is Some('-') {
    sb.write_char(self.advance())
  }
  // Integer part.
  match self.peek() {
    Some('0') => {
      sb.write_char(self.advance())
      if self.peek() is Some(d) && is_digit(d) {
        raise BadNumber(
          { line, col, },
          "invalid number: unexpected digit after leading 0",
        )
      }
    }
    Some(c) if is_digit(c) =>
      for ;; {
        match self.peek() {
          Some(d) if is_digit(d) => sb.write_char(self.advance())
          _ => break
        }
      }
    _ => raise BadNumber({ line, col, }, "invalid number: expected a digit")
  }
  // Fractional part.
  if self.peek() is Some('.') {
    is_float = true
    sb.write_char(self.advance())
    if not_digit_ahead(self) {
      raise BadNumber(
        { line, col, },
        "invalid number: expected a digit after '.'",
      )
    }
    for ;; {
      match self.peek() {
        Some(d) if is_digit(d) => sb.write_char(self.advance())
        _ => break
      }
    }
  }
  // Exponent part.
  if self.peek() is Some('e') || self.peek() is Some('E') {
    is_float = true
    sb.write_char(self.advance())
    if self.peek() is Some('+') || self.peek() is Some('-') {
      sb.write_char(self.advance())
    }
    if not_digit_ahead(self) {
      raise BadNumber(
        { line, col, },
        "invalid number: expected a digit in exponent",
      )
    }
    for ;; {
      match self.peek() {
        Some(d) if is_digit(d) => sb.write_char(self.advance())
        _ => break
      }
    }
  }
  // A number must not be immediately followed by '.', a name-start or a digit.
  match self.peek() {
    Some(c) if c == '.' || is_name_start(c) || is_digit(c) =>
      raise BadNumber(
        { line, col, },
        "invalid number: unexpected trailing character",
      )
    _ => ()
  }
  {
    kind: if is_float {
      FloatVal
    } else {
      IntVal
    },
    value: sb.to_string(),
    line,
    col,
  }
}

///|
/// Whether the next character is not a digit (used to require a digit).
fn not_digit_ahead(lex : Lexer) -> Bool {
  match lex.peek() {
    Some(d) => !is_digit(d)
    None => true
  }
}

///|
/// Read a normal `"..."` string, decoding escape sequences. The cursor is on the
/// opening quote.
fn Lexer::read_string(
  self : Lexer,
  line : Int32,
  col : Int32,
) -> Token raise Refused {
  self.advance() |> ignore // opening quote
  let sb = StringBuilder()
  for ;; {
    match self.peek() {
      None | Some('\n') | Some('\r') =>
        raise BadString({ line, col, }, "unterminated string")
      Some('"') => {
        self.advance() |> ignore
        break
      }
      Some('\\') => {
        self.advance() |> ignore
        self.read_escape(sb, line, col)
      }
      Some(_) => sb.write_char(self.advance())
    }
  }
  { kind: StringVal, value: sb.to_string(), line, col, }
}
