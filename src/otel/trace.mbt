///|
/// OpenTelemetry GraphQL Semantic Conventions extension built on `@moontel`.
///
/// Records operation-level and field-level spans without leaking sensitive
/// variable values into span attributes.
pub struct OtelExtension {
  tracer_name : String
  record_fields : Bool
  spans : Array[RecordedSpan]
  mut field_count : Int32
  mut error_count : Int32
}

///|
/// A captured telemetry span entry emitted by `OtelExtension`.
pub(all) struct RecordedSpan {
  name : String
  attributes : Map[String, String]
}

///|
/// Create a new `OtelExtension`.
pub fn OtelExtension::new(
  tracer_name~ : String = "moongql",
  record_fields~ : Bool = false,
) -> OtelExtension {
  { tracer_name, record_fields, spans: [], field_count: 0, error_count: 0, }
}

///|
/// Total number of fields resolved under this extension instance.
pub fn OtelExtension::fields_seen(self : OtelExtension) -> Int32 {
  self.field_count
}

///|
/// Increment the recorded error count.
pub fn OtelExtension::record_error(self : OtelExtension) -> Unit {
  self.error_count = self.error_count + 1
}

///|
/// Total number of field errors recorded under this extension instance.
pub fn OtelExtension::errors_seen(self : OtelExtension) -> Int32 {
  self.error_count
}

///|
/// Snapshot of recorded OpenTelemetry-compatible GraphQL spans.
pub fn OtelExtension::recorded(self : OtelExtension) -> Array[RecordedSpan] {
  self.spans.copy()
}

///|
/// Record an operation span with GraphQL semantic convention attributes.
/// Variable values are intentionally omitted to avoid leaking sensitive inputs.
pub fn OtelExtension::start_operation(
  self : OtelExtension,
  operation_name? : String,
  operation_type~ : String = "query",
) -> Unit {
  let name = match operation_name {
    Some(n) => operation_type + " " + n
    None => operation_type
  }
  let attrs : Map[String, String] = Map([
    ("otel.scope.name", self.tracer_name),
    ("graphql.operation.type", operation_type),
  ])
  if operation_name is Some(n) {
    attrs["graphql.operation.name"] = n
  }
  self.spans.push({ name, attributes: attrs, })
}

///|
/// Produce a `@moontel.Attributes` map suitable for meters/counters.
pub fn graphql_attributes(
  operation_type : String,
  operation_name? : String,
) -> @moontel.Attributes {
  let mut attrs = @moontel.Attributes::new().with_attribute(
    "graphql.operation.type",
    @moontel.Value::Str(operation_type),
  )
  if operation_name is Some(n) {
    attrs = attrs.with_attribute(
      "graphql.operation.name",
      @moontel.Value::Str(n),
    )
  }
  attrs
}

///|
/// Implement `@exec.Extension` so `OtelExtension` plugs directly into `Resolvers::hook`.
pub impl @exec.Extension for OtelExtension with fn on_field(self, info) {
  self.field_count = self.field_count + 1
  if self.record_fields {
    let attrs : Map[String, String] = Map([
      ("otel.scope.name", self.tracer_name),
      ("graphql.field.name", info.field_name),
    ])
    self.spans.push({ name: info.field_name, attributes: attrs, })
  }
}

///|
pub impl @exec.Extension for OtelExtension with fn on_result(
  _self,
  _info,
  value,
) {
  value
}
