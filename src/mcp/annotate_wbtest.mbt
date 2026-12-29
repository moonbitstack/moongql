///|
test "MCP tool hints and output schema generation" {
  let q = tool_hint_for(false)
  assert_true(q.read_only && q.idempotent && !q.destructive)
  let m = tool_hint_for(true)
  assert_true(!m.read_only && m.destructive)

  let s = @schema.Schema::new()
  let user = s.object("User")
  user.field("id", @schema.NonNull(@schema.Scalar("ID")))
  user.field("age", @schema.Scalar("Int"))
  let out = output_schema_for(s, "User")
  assert_true(out.stringify().contains("\"integer\""))
}
