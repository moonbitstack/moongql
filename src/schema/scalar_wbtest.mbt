// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
priv struct UpperScalar {}

///|
impl ScalarCodec for UpperScalar with fn scalar_name(_self) {
  "Upper"
}

///|
impl ScalarCodec for UpperScalar with fn serialize(_self, v) {
  match v {
    String(s) => Json::string(s.to_upper())
    other => other
  }
}

///|
impl ScalarCodec for UpperScalar with fn parse_value(_self, v) {
  match v {
    String(s) => Json::string(s.to_lower())
    other => other
  }
}

///|
test "Schema::scalar_codec wires serialize and parse_value separately" {
  let schema = Schema::new()
  schema.scalar_codec(UpperScalar::{ }, description="Case-normalizing scalar")
  guard schema.scalar_by_name("Upper") is Some(sc) else {
    fail("expected Upper scalar")
  }
  assert_eq((sc.serialize)(Json::string("abc")), Json::string("ABC"))
  assert_eq((sc.parse_value)(Json::string("XYZ")), Json::string("xyz"))
  assert_eq(sc.description, Some("Case-normalizing scalar"))
}
