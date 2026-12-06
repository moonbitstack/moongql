# moongql-mcp

Model Context Protocol server bridge for [`moonbitstack/moongql`](https://github.com/moonbitstack/moongql).

```moonbit
test {
  let schema = @moongql.Schema::new()
  let resolvers = @moongql.Resolvers::new()
  let tools = @mcp.Mcp::of(schema=schema, resolvers=resolvers)
  let server = tools.server(name="shop")
  let asgi = server.to_asgi()
  let _ = asgi
}
```

Customize tool generation with `Exposure`:

```moonbit
test {
  let schema = @moongql.Schema::new()
  let resolvers = @moongql.Resolvers::new()
  let open = @mcp.Mcp::of(
    schema=schema,
    resolvers=resolvers,
    exposure={ prefix: "shop_", mutations: false, depth: 3, width: 20 },
  )
  let named = open.server(name="shop", version="1.0.0")
  let _ = named
}
```
