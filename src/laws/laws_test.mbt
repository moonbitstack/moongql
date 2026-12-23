///|
test "moongql formal laws" {
  assert_eq(@laws.remaining_query_depth(3, 15), 12)
  assert_true(@laws.within_complexity(50, 100))
  assert_false(@laws.within_complexity(150, 100))
  assert_eq(@laws.clamp_alias_limit(-1), 0)
  assert_eq(@laws.clamp_alias_limit(999), 256)
  assert_eq(@laws.clamp_alias_limit(16), 16)
  assert_eq(@laws.zero_depth_full_budget(15), 15)
  assert_eq(@laws.zero_depth_full_budget(0), 0)
}
