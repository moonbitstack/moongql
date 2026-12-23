///|
pub fn remaining_query_depth(
  depth : Int32,
  max_depth : Int32,
) -> Int32 where {
  proof_require: valid_query_budget(depth, max_depth),
  proof_ensure: r => r >= 0 && depth + r == max_depth,
} {
  max_depth - depth
}

///|
#proof_pure
pub fn within_complexity(cost : Int32, limit : Int32) -> Bool {
  cost >= 0 && cost <= limit
}

///|
pub fn clamp_alias_limit(
  aliases : Int32,
) -> Int32 where {
  proof_ensure: r => r >= 0 && r <= 256,
} {
  if aliases < 0 {
    0
  } else if aliases > 256 {
    256
  } else {
    aliases
  }
}

///|
pub fn zero_depth_full_budget(
  max_depth : Int32,
) -> Int32 where {
  proof_require: max_depth >= 0 && max_depth <= 1000000,
  proof_ensure: r => r == max_depth,
} {
  max_depth - 0
}
