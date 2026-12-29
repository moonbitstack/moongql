///|
test "oneOf validates exactly one non-null field" {
  let allowed = ["id", "email"]
  let empty : Map[String, Json] = Map([])
  assert_true(
    validate_one_of("UserBy", allowed, Json(Map([("id", Json("1"))]))) is None,
  )
  assert_true(validate_one_of("UserBy", allowed, Json(empty)) is Some(_))
  assert_true(
    validate_one_of(
      "UserBy",
      allowed,
      Json(Map([("id", Json("1")), ("email", Json("a@b.c"))])),
    )
    is Some(_),
  )
  assert_true(
    validate_one_of("UserBy", allowed, Json(Map([("id", Json::null())])))
    is Some(_),
  )
  assert_true(
    validate_one_of("UserBy", allowed, Json(Map([("phone", Json("123"))])))
    is Some(_),
  )
}

///|
test "Schema::one_of_input registers @oneOf directive" {
  let s = Schema::new()
  let ty = s.one_of_input("Lookup")
  ty.field("id", NonNull(Scalar("ID")))
  ty.field("slug", Scalar("String"))
  assert_true(s.is_one_of("Lookup"))
  assert_true(
    s.validate_one_of("Lookup", Json(Map([("id", Json("42"))]))) is None,
  )
  assert_true(
    s.validate_one_of("Lookup", Json(Map([("slug", Json::null())]))) is Some(_),
  )
}
