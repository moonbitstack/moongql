///|
test "Federation v2.5 directive registry recognizes new directives" {
  assert_true(is_v25_directive("composeDirective"))
  assert_true(is_v25_directive("interfaceObject"))
  assert_true(is_v25_directive("authenticated"))
  assert_true(is_v25_directive("requiresScopes"))
  assert_true(is_v25_directive("policy"))
  assert_false(is_v25_directive("unknownDir"))
  assert_true(v25_link_imports().length() >= 13)
}
