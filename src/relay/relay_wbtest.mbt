///|
test "Relay global ID round-trips and rejects malformed input" {
  let gid = encode_global_id("User", "42")
  assert_eq(decode_global_id(gid), Some(("User", "42")))
  assert_eq(decode_global_id("!!!bad!!!"), None)
}

///|
test "Relay cursor connection forward and backward slicing" {
  let items = ["a", "b", "c", "d", "e"]
  let p1 = slice_connection(items, first=2)
  assert_eq(p1.edges.length(), 2)
  assert_eq(p1.edges[0].node, "a")
  assert_eq(p1.edges[1].node, "b")
  assert_eq(p1.page_info.has_previous_page, false)
  assert_eq(p1.page_info.has_next_page, true)

  let p2 = slice_connection(
    items,
    first=2,
    after=p1.page_info.end_cursor.unwrap(),
  )
  assert_eq(p2.edges.length(), 2)
  assert_eq(p2.edges[0].node, "c")
  assert_eq(p2.edges[1].node, "d")
  assert_eq(p2.page_info.has_previous_page, true)
  assert_eq(p2.page_info.has_next_page, true)

  let tail = slice_connection(items, last=2)
  assert_eq(tail.edges.length(), 2)
  assert_eq(tail.edges[0].node, "d")
  assert_eq(tail.edges[1].node, "e")
  assert_eq(tail.page_info.has_previous_page, true)
  assert_eq(tail.page_info.has_next_page, false)
}
