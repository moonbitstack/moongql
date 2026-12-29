///|
/// Encode a non-negative integer offset into an opaque Relay cursor string.
pub fn encode_cursor(offset : Int32) -> String {
  @moonbase.encode(@utf8.encode("cursor:" + offset.to_string()), b64url)
}

///|
/// Decode an opaque Relay cursor string back into its integer offset.
/// Returns `None` if the cursor is malformed or negative.
pub fn decode_cursor(cursor : String) -> Int32? {
  let bytes = @moonbase.decode(cursor, b64url) catch { _ => return None }
  let text = @utf8.decode(bytes) catch { _ => return None }
  if !text.has_prefix("cursor:") {
    return None
  }
  let num_str = text[7:text.length()].to_owned()
  if num_str.is_empty() {
    return None
  }
  let mut val = 0
  for ch in num_str {
    if ch < '0' || ch > '9' {
      return None
    }
    val = val * 10 + (ch.to_int() - '0'.to_int())
  }
  Some(val)
}
