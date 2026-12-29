///|
test "GqlConfig resolves overrides and blocks introspection when disabled" {
  let base = GqlConfig::default()
  let prod = GqlConfig::resolve(base~, max_depth=8, disable_introspection=true)
  assert_eq(prod.max_depth, 8)
  assert_eq(prod.max_cost, 500)
  assert_true(prod.disable_introspection)

  let doc = @lang.parse("{ __schema { queryType { name } } }")
  let errs = guard_document(doc, prod)
  assert_eq(errs.length(), 1)
  assert_true(errs[0].message.contains("introspection"))
}

///|
test "FieldError implements moonward ErrorClassified" {
  let e : FieldError = FieldError("bad")
  assert_eq(
    @moonward.ErrorClassified::error_class(e),
    @moonward.ErrorClass::Refused,
  )
}
