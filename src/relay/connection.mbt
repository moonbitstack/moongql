///|
/// Relay `PageInfo` metadata for a cursor connection slice.
pub(all) struct PageInfo {
  has_previous_page : Bool
  has_next_page : Bool
  start_cursor : String?
  end_cursor : String?
}

///|
/// A single Relay `Edge[T]` pairing a cursor with its node value.
pub(all) struct Edge[T] {
  cursor : String
  node : T
}

///|
/// A Relay `Connection[T]` containing a page of edges and `PageInfo`.
pub(all) struct Connection[T] {
  edges : Array[Edge[T]]
  page_info : PageInfo
  total_count : Int32
}

///|
/// Error raised when Relay connection pagination arguments are invalid.
#derive(Eq)
pub(all) suberror ConnectionError {
  InvalidCursor(String)
  NegativeArgument(String)
}

///|
/// Slice an in-memory array according to the Relay Cursor Connections spec.
/// Supports forward (`first` / `after`) and backward (`last` / `before`)
/// pagination, clamped to `max_page_size`.
pub fn[T] slice_connection(
  items : Array[T],
  first? : Int32,
  after? : String,
  last? : Int32,
  before? : String,
  max_page_size~ : Int32 = 100,
) -> Connection[T] raise ConnectionError {
  let len = items.length()
  let mut start = 0
  let mut end = len
  if first is Some(f) {
    if f < 0 {
      raise NegativeArgument("first must be non-negative")
    }
  }
  if last is Some(l) {
    if l < 0 {
      raise NegativeArgument("last must be non-negative")
    }
  }
  if after is Some(c) {
    match decode_cursor(c) {
      Some(off) => if off + 1 > start { start = off + 1 }
      None => raise InvalidCursor("invalid after cursor")
    }
  }
  if before is Some(c) {
    match decode_cursor(c) {
      Some(off) => if off < end { end = off }
      None => raise InvalidCursor("invalid before cursor")
    }
  }
  if start > end {
    start = end
  }
  let mut has_prev = start > 0
  let mut has_next = end < len
  let cap = if max_page_size < 1 { 1 } else { max_page_size }
  if first is Some(f) {
    let take = if f > cap { cap } else { f }
    if end - start > take {
      end = start + take
      has_next = true
    }
  }
  if last is Some(l) {
    let take = if l > cap { cap } else { l }
    if end - start > take {
      start = end - take
      has_prev = true
    }
  }
  let edges : Array[Edge[T]] = []
  for i = start; i < end; i = i + 1 {
    edges.push({ cursor: encode_cursor(i), node: items[i], })
  }
  let start_cursor = if edges.is_empty() { None } else { Some(edges[0].cursor) }
  let end_cursor = if edges.is_empty() {
    None
  } else {
    Some(edges[edges.length() - 1].cursor)
  }
  {
    edges,
    page_info: {
      has_previous_page: has_prev,
      has_next_page: has_next,
      start_cursor,
      end_cursor,
    },
    total_count: len,
  }
}

///|
/// Render `PageInfo` to its standard GraphQL JSON object shape.
pub fn PageInfo::to_json(self : PageInfo) -> Json {
  Json(
    Map([
      ("hasPreviousPage", Json(self.has_previous_page)),
      ("hasNextPage", Json(self.has_next_page)),
      (
        "startCursor",
        match self.start_cursor {
          Some(s) => Json(s)
          None => Json::null()
        },
      ),
      (
        "endCursor",
        match self.end_cursor {
          Some(s) => Json(s)
          None => Json::null()
        },
      ),
    ]),
  )
}
