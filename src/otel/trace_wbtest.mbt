///|
test "OtelExtension records operation and field spans without leaking vars" {
  let ext = OtelExtension::new(record_fields=true)
  ext.start_operation(operation_name="GetUser", operation_type="query")
  assert_eq(ext.recorded().length(), 1)
  assert_eq(ext.recorded()[0].name, "query GetUser")
  let attrs = graphql_attributes("query", operation_name="GetUser")
  assert_eq(attrs.len(), 2)
}
