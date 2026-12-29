///|
/// Serialise a GraphQL response body under the negotiated media type.
fn wire_response(wire : Wire, body : Json) -> @moonasgi.Response {
  @moonasgi.Response::new(
    wire_status(wire, body),
    [("content-type", wire_content_type(wire))],
    @utf8.encode(@moonjson.dumps(body)),
  )
}

///|
/// Percent-decode one query-string component using `moonurl.unescape`, with `+`
/// mapped to space as `application/x-www-form-urlencoded` requires.
fn query_params(qs : Bytes) -> Map[String, String] {
  let out : Map[String, String] = Map([])
  for pair in split_on(@utf8.decode_lossy(qs[:]), '&') {
    if pair == "" {
      continue
    }
    let cut = split_on(pair, '=')
    let decode = fn(s : String) -> String {
      let spaced = StringBuilder()
      for c in s {
        spaced.write_char(if c == '+' { ' ' } else { c })
      }
      @utf8.decode_lossy(
        @moonurl.unescape(@utf8.encode(spaced.to_string())[:])[:],
      )
    }
    let name = decode(cut[0])
    let value = if cut.length() > 1 { decode(cut[1:].join("=")) } else { "" }
    if out.get(name) is None {
      out[name] = value
    }
  }
  out
}

///|
/// Pull `query`, `variables` and `operationName` out of a parsed request body.
/// A missing or non-string `query` yields `None`; `variables` defaults to empty
/// and `operationName` to `None`, matching the GraphQL-over-HTTP request shape.

///|
/// Read the three request parameters, refusing a value of the wrong type rather
/// than ignoring it: a `variables` that is a string is a client bug, and saying so
/// is more useful than running the operation without its variables.
fn read_request(
  body : Json,
) -> Result[(String?, Map[String, Json], String?), String] {
  let m = match body {
    Object(m) => m
    _ => return Err("Request body must be a JSON object")
  }
  let query = match m.get("query") {
    None | Some(Null) => None
    Some(String(q)) => Some(q)
    Some(_) => return Err("The 'query' parameter must be a string")
  }
  let variables = match m.get("variables") {
    None | Some(Null) => Map([])
    Some(Object(v)) => v
    Some(_) => return Err("The 'variables' parameter must be an object")
  }
  let operation_name = match m.get("operationName") {
    None | Some(Null) => None
    Some(String(n)) => Some(n)
    Some(_) => return Err("The 'operationName' parameter must be a string")
  }
  match m.get("extensions") {
    None | Some(Null) | Some(Object(_)) => ()
    Some(_) => return Err("The 'extensions' parameter must be an object")
  }
  Ok((query, variables, operation_name))
}

///|
fn read_extensions(body : Json) -> Map[String, Json] {
  match body {
    Object(m) =>
      match m.get("extensions") {
        Some(Object(ext)) => ext
        _ => Map([])
      }
    _ => Map([])
  }
}

///|
fn parse_extensions_param(
  params : Map[String, String],
) -> Result[Map[String, Json], String] {
  match params.get("extensions") {
    None => Ok(Map([]))
    Some(text) =>
      match
        (@moonjson.loads(text, flavor=@moonjson.strict) catch {
          _ => return Err("The 'extensions' parameter is not valid JSON")
        }) {
        Object(m) => Ok(m)
        _ => Err("The 'extensions' parameter must be an object")
      }
  }
}

///|
/// Run one GraphQL request out of a parsed body, or report the request-level
/// failure that stops it.
fn run_body(
  schema : @schema.Schema,
  resolvers : @exec.Resolvers,
  body : Json,
  cache? : QueryCache,
) -> Result[Json, String] {
  let (raw_query, variables, operation_name) = match read_request(body) {
    Ok(r) => r
    Err(m) => return Err(m)
  }
  let query = match cache {
    None => raw_query
    Some(c) =>
      match c.resolve_apq(raw_query, read_extensions(body)) {
        Ok(q) => q
        Err(err) => return Ok(@exec.build_response(None, [err]))
      }
  }
  match query {
    None => Err("No GraphQL query found in request body")
    Some(q) => {
      match cache {
        Some(c) =>
          ignore(
            c.parse_sync(q) catch {
              _ =>
                return Ok(
                  @exec.execute(
                    schema,
                    resolvers,
                    q,
                    variables~,
                    operation_name?,
                  ),
                )
            },
          )
        None => ()
      }
      Ok(@exec.execute(schema, resolvers, q, variables~, operation_name?))
    }
  }
}

///|
/// Serve a `GET` carrying a `?query=`. The specification allows only query
/// operations here, a `GET` being safe and idempotent, so a mutation or
/// subscription is a 405; the parameters are the request body's fields spelled out
/// in the URL, with `variables` a JSON object encoded as a string.
fn get_request(
  schema : @schema.Schema,
  resolvers : @exec.Resolvers,
  wire : Wire,
  params : Map[String, String],
  query : String,
  cache? : QueryCache,
) -> @moonasgi.Response {
  let operation_name : String? = params.get("operationName")
  let variables : Map[String, Json] = match params.get("variables") {
    None => Map([])
    Some(text) =>
      match
        (@moonjson.loads(text, flavor=@moonjson.strict) catch {
          _ =>
            return error_response(
              400, "The 'variables' parameter is not valid JSON",
            )
        }) {
        Object(m) => m
        _ => Map([])
      }
  }
  match cache {
    Some(c) => {
      let _ : @lang.Document? = Some(c.parse_sync(query)) catch { _ => None }
    }
    None => ()
  }
  // A parse or validation failure falls through to `execute`, which reports it
  // once in the response body rather than as a transport error.
  if operation_type_of(schema, query, operation_name) is Ok(op) &&
    !(op is Query) {
    return error_response(
      405, "GET supports query operations only; use POST for a mutation or subscription",
    )
  }
  wire_response(
    wire,
    @exec.execute(schema, resolvers, query, variables~, operation_name?),
  )
}

///|
/// Serve a `POST`: the media type must be `application/json`, and the body is
/// either one request object or an array of them, answered by an array of results
/// in the same order. Batching is outside the specification, which describes one
/// request per POST; it is served here because clients that coalesce queries send
/// it.
fn post_request(
  schema : @schema.Schema,
  resolvers : @exec.Resolvers,
  wire : Wire,
  req : @moonasgi.Request,
  cache? : QueryCache,
) -> @moonasgi.Response {
  match req_header(req, "content-type") {
    None =>
      return error_response(
        415, "POST requires a Content-Type of application/json",
      )
    Some(ct) =>
      if !ci_eq(media_type(ct), "application/json") {
        return error_response(
          415,
          "Unsupported Content-Type '" + media_type(ct) + "'",
        )
      }
  }
  let body = @moonjson.loads(
    @utf8.decode_lossy(req.body[:]),
    flavor=@moonjson.strict,
  ) catch {
    _ => return error_response(400, "Request body is not valid JSON")
  }
  match body {
    Array(items) => {
      if items.is_empty() {
        return error_response(400, "GraphQL batch must not be empty")
      }
      let results : Array[Json] = []
      for item in items {
        results.push(
          match run_body(schema, resolvers, item, cache?) {
            Ok(r) => r
            Err(m) => @exec.build_response(None, [@lang.GqlError::msg(m)])
          },
        )
      }
      wire_response(wire, Json(results))
    }
    _ =>
      match run_body(schema, resolvers, body, cache?) {
        Ok(r) => wire_response(wire, r)
        Err(m) => error_response(400, m)
      }
  }
}

///|
/// Build the moonasgi request handler for a schema and its resolvers, following
/// the GraphQL-over-HTTP specification.
///
/// A `POST` on `path` executes an `application/json` body — one request object, or
/// an array of them for a batch. A `GET` with a `?query=` executes a query
/// operation (only a query: a mutation there is a 405); a `GET` without one serves
/// the IDE `ide` names (the MoonQL page by default, or `off` for a 405). The response
/// media type is negotiated from `Accept`: a client asking for
/// `application/graphql-response+json` gets it, and with it the status codes that
/// separate a request error (400) from a field error (200); anything else gets
/// `application/json` and a 200. Lift it onto an `AsgiApp` with `graphql_app`, or
/// drive it directly with moonasgi's `TestClient`.
pub fn graphql_handler(
  schema : @schema.Schema,
  resolvers : @exec.Resolvers,
  path~ : String = "/graphql",
  ide~ : Ide = site,
  cache? : QueryCache,
) -> @moonasgi.Handler {
  fn(req : @moonasgi.Request) -> @moonasgi.Response {
    if req.path != path {
      return error_response(404, "Not Found")
    }
    let wire = match wire_of(req_header(req, "accept")) {
      Some(w) => w
      None =>
        return error_response(
          406, "Not Acceptable: this endpoint serves application/graphql-response+json or application/json",
        )
    }
    match req.http_method {
      "GET" | "HEAD" => {
        let params = query_params(req.query_string)
        let resolved : String? = match cache {
          None => params.get("query")
          Some(c) => {
            let exts = match parse_extensions_param(params) {
              Ok(m) => m
              Err(msg) => return error_response(400, msg)
            }
            match c.resolve_apq(params.get("query"), exts) {
              Ok(q) => q
              Err(err) =>
                return wire_response(wire, @exec.build_response(None, [err]))
            }
          }
        }
        match resolved {
          Some(q) => get_request(schema, resolvers, wire, params, q, cache?)
          None =>
            if ide.is_off() {
              error_response(405, "Method Not Allowed")
            } else {
              @moonasgi.Response::new(
                200,
                [("content-type", "text/html; charset=utf-8")],
                @utf8.encode(ide.html(endpoint=path, schema~)),
              )
            }
        }
      }
      "POST" => post_request(schema, resolvers, wire, req, cache?)
      _ => error_response(405, "Method Not Allowed")
    }
  }
}
