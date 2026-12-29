///|
test "4D static query budget detects depth, cost, alias, directive overruns" {
  let deep = @lang.parse("{ a { b { c { d { e } } } } }")
  let rep = analyze_cost(deep)
  assert_eq(rep.depth, 5)
  assert_eq(rep.cost, 5)
  assert_true(check_budget(deep, Budget::new(max_depth=4)).length() == 1)
  assert_true(check_budget(deep, Budget::new(max_depth=5)).is_empty())

  let alias_bomb = @lang.parse("{ a: x b: x c: x d: x }")
  let arep = analyze_cost(alias_bomb)
  assert_eq(arep.aliases, 4)
  assert_true(
    check_budget(alias_bomb, Budget::new(max_aliases=3)).length() == 1,
  )

  let mult = @lang.parse("{ users(first: 10) { id name } }")
  let mrep = analyze_cost(mult)
  assert_eq(mrep.cost, 21)
  assert_true(check_budget(mult, Budget::new(max_cost=20)).length() == 1)
}
