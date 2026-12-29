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

///|
/// `@oneOf` mutual exclusion: valid if and only if exactly one field is present and non-null.
pub fn one_of_exactly_one(
  present_count : Int32,
  null_count : Int32,
) -> Bool where {
  proof_require: present_count >= 0 &&
  null_count >= 0 &&
  null_count <= present_count,
  proof_ensure: r => r == (present_count == 1 && null_count == 0),
} {
  present_count == 1 && null_count == 0
}

///|
/// Relay connection slice length never exceeds `max_page` or remaining items.
pub fn relay_slice_len(
  total : Int32,
  start : Int32,
  requested : Int32,
  max_page : Int32,
) -> Int32 where {
  proof_require: total >= 0 &&
  start >= 0 &&
  start <= total &&
  requested >= 0 &&
  max_page >= 1,
  proof_ensure: r => r >= 0 && r <= max_page && r <= total - start,
} {
  let rem = total - start
  let cap = if requested > max_page { max_page } else { requested }
  if rem < cap {
    rem
  } else {
    cap
  }
}

///|
/// Clamped Relay start offset stays within `[0, total]`.
pub fn relay_clamp_offset(
  offset : Int32,
  total : Int32,
) -> Int32 where {
  proof_require: total >= 0,
  proof_ensure: r => r >= 0 && r <= total,
} {
  if offset < 0 {
    0
  } else if offset > total {
    total
  } else {
    offset
  }
}

///|
/// Cost budget deduction is non-negative and monotone.
pub fn deduct_cost_budget(
  remaining : Int32,
  step_cost : Int32,
) -> Int32 where {
  proof_require: remaining >= 0 && step_cost >= 0 && step_cost <= remaining,
  proof_ensure: r => r >= 0 && r <= remaining && r + step_cost == remaining,
} {
  remaining - step_cost
}

///|
/// Non-null error bubbling stops at the nearest nullable ancestor within `[0, depth]`.
pub fn bubble_error_depth(
  depth : Int32,
  nullable_ancestor : Int32,
) -> Int32 where {
  proof_require: depth >= 0 &&
  nullable_ancestor >= 0 &&
  nullable_ancestor <= depth,
  proof_ensure: r => r >= 0 && r <= depth,
} {
  nullable_ancestor
}

///|
/// Federation `_entities` preserves cardinality between input representations and output array.
pub fn federation_entity_count(
  input_count : Int32,
  matched_count : Int32,
  null_count : Int32,
) -> Int32 where {
  proof_require: input_count >= 0 &&
  matched_count >= 0 &&
  null_count >= 0 &&
  matched_count + null_count == input_count,
  proof_ensure: r => r == input_count,
} {
  matched_count + null_count
}

///|
/// Upload byte budget deduction never underflows below zero.
pub fn upload_budget_left(
  limit : Int32,
  used : Int32,
  chunk : Int32,
) -> Int32 where {
  proof_require: limit >= 0 &&
  used >= 0 &&
  chunk >= 0 &&
  used <= limit &&
  chunk <= limit - used,
  proof_ensure: r => r >= 0 && r <= limit,
} {
  limit - used - chunk
}

///|
/// Total alias cost stays bounded by `max_aliases * unit_cost` under safe bounds.
pub fn bounded_alias_cost(
  aliases : Int32,
  unit_cost : Int32,
) -> Int32 where {
  proof_require: aliases >= 0 &&
  aliases <= 256 &&
  unit_cost >= 0 &&
  unit_cost <= 1000,
  proof_ensure: r => r >= 0 && r <= 256000,
} {
  aliases * unit_cost
}
