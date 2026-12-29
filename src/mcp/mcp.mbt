// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// A schema offered to an agent: one tool per root field, over the Model Context
/// Protocol, so a client that knows nothing about GraphQL can still read what the
/// endpoint knows.
///
/// The schema is the only description of the calls — a tool's name is the field's
/// name, its input schema is built from the field's arguments, and what it answers
/// is the field's value. Nothing is written twice, and a field added to the schema
/// appears as a tool the next time the server lists them.
///
/// The other half of the protocol is the escape hatch: `graphql_query` runs a
/// document the agent wrote, against the same schema, for the questions one flat
/// tool call cannot express.

///|
/// How much of a schema to offer. The defaults are the cautious end: no
/// mutations (a tool call is not a confirmation), two levels of selection, and at
/// most a dozen fields per level, which keeps an answer small enough to read.
pub(all) struct Exposure {
  /// Prepended to every tool name, so two schemas on one host do not collide.
  prefix : String
  /// Whether the mutation root is offered as tools, and whether `graphql_query`
  /// accepts a mutation document.
  mutations : Bool
  /// How many levels of fields a tool selects. A field whose type is composite
  /// selects its own fields until this depth is spent.
  depth : Int32
  /// How many fields one level may select, in schema order.
  width : Int32
}

///|
/// The preset: no mutations, two levels deep, twelve fields wide.
pub let exposure : Exposure = {
  prefix: "",
  mutations: false,
  depth: 2,
  width: 12,
}

///|
/// A schema and the resolvers behind it, offered over MCP.
pub struct Mcp {
  schema : @schema.Schema
  resolvers : @exec.Resolvers
  exposure : Exposure
}

///|
/// Offer `schema`, answered by `resolvers`, with `exposure` deciding how much of
/// it is visible.
pub fn Mcp::of(
  schema~ : @schema.Schema,
  resolvers~ : @exec.Resolvers,
  exposure~ : Exposure = exposure,
) -> Mcp {
  { schema, resolvers, exposure, }
}

///|
/// An MCP server with this schema attached, ready to be mounted: pass it to
/// `Server::to_asgi` for Streamable HTTP, or to `run_stdio` for a client that
/// starts it as a subprocess.
///
/// The instructions the server reports are the SDL, so an agent that reads them
/// can write documents for `graphql_query` without another round trip.
pub fn Mcp::server(
  self : Mcp,
  name~ : String,
  version~ : String = "1.0.0",
) -> @moonmcp.Server {
  let server = @moonmcp.Server::new(
    name,
    version~,
    instructions=self.schema.to_sdl(),
  )
  self.attach(server)
  server
}

///|
/// Add this schema's tools, and the SDL as a resource, to a server the caller
/// already holds. Registering onto a server of one's own is how a schema joins
/// the tools a program offers for other reasons.
pub fn Mcp::attach(self : Mcp, server : @moonmcp.Server) -> Unit {
  for f in root_fields(self.schema, "Query") {
    let field = f
    let description = match field.description {
      Some(d) => d
      None => "Query." + field.name
    }
    self.add_tool(server, "Query", field, description)
  }
  if self.exposure.mutations {
    for f in root_fields(self.schema, "Mutation") {
      let field = f
      let description = match field.description {
        Some(d) => d
        None => "Mutation." + field.name
      }
      self.add_tool(server, "Mutation", field, description)
    }
  }
  let query_tool = self.exposure.prefix + "graphql_query"
  let writes = self.exposure.mutations
  let tool = @moonmcp.Tool::new(
    query_tool,
    parameters=document_schema(),
    run_fn=async fn(args) raise @moonmcp.McpError {
      let value = self.run_document(args, writes~) catch {
        e =>
          return @moonmcp.ToolResult::new(
            content=[@moonmcp.text_block("the request failed: \{e}")],
            is_error=true,
          )
      }
      tool_result(value)
    },
    description="Run a GraphQL document against this schema, with its variables. The server's instructions carry the schema in SDL.",
  ) catch {
    e => abort("graphql_query: \{e}")
  }
  server.add_tool(tool)
  server.resource(
    self.exposure.prefix + "graphql://schema",
    fn() { self.schema.to_sdl() },
    name="schema",
    description="The schema this server answers from, in SDL.",
    mime_type="application/graphql",
  )
}

///|
/// Register one root field as a tool: its arguments are the input schema, and the
/// value it answers is the result.
fn Mcp::add_tool(
  self : Mcp,
  server : @moonmcp.Server,
  root : String,
  field : @schema.Field,
  description : String,
) -> Unit {
  let tool = @moonmcp.Tool::new(
    self.exposure.prefix + field.name,
    parameters=self.input_schema(field),
    run_fn=async fn(args) raise @moonmcp.McpError {
      let value = self.answer(root, field, args) catch {
        e =>
          return @moonmcp.ToolResult::new(
            content=[@moonmcp.text_block("the request failed: \{e}")],
            is_error=true,
          )
      }
      tool_result(value)
    },
    description~,
  ) catch {
    e => abort("\{field.name}: \{e}")
  }
  server.add_tool(tool)
}
