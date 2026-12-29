///|
/// RFC 4648 URL-safe Base64 alphabet (unpadded) used for Relay global IDs and cursors.
let b64url : @moonbase.Alphabet = @moonbase.Alphabet::of(
  "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_",
)

///|
/// Encode a Relay global ID from `(type_name, local_id)` into URL-safe Base64.
pub fn encode_global_id(type_name : String, id : String) -> String {
  let raw = type_name + ":" + id
  @moonbase.encode(@utf8.encode(raw), b64url)
}

///|
/// Decode a Relay global ID back into `(type_name, local_id)`.
/// Returns `None` if the base64 is invalid, not valid UTF-8, or lacks a `:` separator.
pub fn decode_global_id(global_id : String) -> (String, String)? {
  let bytes = @moonbase.decode(global_id, b64url) catch { _ => return None }
  let text = @utf8.decode(bytes) catch { _ => return None }
  match text.find(":") {
    Some(idx) => {
      if idx <= 0 {
        return None
      }
      let ty = text[0:idx].to_owned()
      let id = text[idx + 1:text.length()].to_owned()
      if id.is_empty() {
        None
      } else {
        Some((ty, id))
      }
    }
    None => None
  }
}

///|
/// A Relay `Node` interface descriptor.
pub fn node_sdl() -> String {
  "interface Node {\n  id: ID!\n}"
}
