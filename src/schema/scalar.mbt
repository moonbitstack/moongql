// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Open contract for a custom GraphQL scalar codec. Third-party scalars
/// implement this trait and register via `Schema::scalar_codec`.
pub(open) trait ScalarCodec {
  fn scalar_name(Self) -> String
  fn serialize(Self, Json) -> Json
  fn parse_value(Self, Json) -> Json
}

///|
/// Register a custom scalar backed by a `ScalarCodec` implementation on this
/// schema.
pub fn[C : ScalarCodec] Schema::scalar_codec(
  self : Schema,
  codec : C,
  spec_url? : String,
  description? : String,
) -> Unit {
  self.scalar(
    codec.scalar_name(),
    serialize=v => codec.serialize(v),
    parse_value=v => codec.parse_value(v),
    spec_url?,
    description?,
  )
}
