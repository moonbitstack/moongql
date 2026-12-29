///|
/// ExecuteSelectionSet (GraphQL spec §6.3): collect fields on `obj`, execute
/// each group in order, and assemble the result object. A non-null field that
/// nulls out raises `NullBubble`, propagating to null this whole object.
fn Exec::execute_selection_set(
  self : Exec,
  obj : @schema.ObjectType,
  selections : Array[@lang.Selection],
  parent : Json,
  path : Array[Json],
) -> Json raise NullBubble {
  let keys : Array[String] = []
  let groups : Map[String, Array[@lang.QueryField]] = Map([])
  self.collect_fields(obj, selections, Map([]), keys, groups)
  let result : Map[String, Json] = Map([])
  for key in keys {
    let group = match groups.get(key) {
      Some(g) => g
      None => continue
    }
    let fpath = path.copy()
    fpath.push(Json(key))
    result[key] = self.execute_field(obj, group, parent, fpath)
  }
  Json(result)
}

///|
/// The parsed and validated inputs of one execution: the chosen operation and
/// the coerced variable values, or a request-level error list.
priv struct Prepared {
  operation : @lang.OperationDefinition
  root_type : String
}

///|
/// Select the operation to run and its root type. With no name, a single
/// operation is chosen; a name selects a matching operation. Returns the
/// operation plus its root type name, or a request error.
fn select_operation(
  schema : @schema.Schema,
  doc : @lang.Document,
  operation_name : String?,
) -> Result[Prepared, @lang.GqlError] {
  let ops : Array[@lang.OperationDefinition] = []
  for def in doc.definitions {
    match def {
      @lang.OperationDef(op) => ops.push(op)
      @lang.FragmentDef(_) | @lang.TypeSystemDef(_) => ()
    }
  }
  if ops.length() == 0 {
    return Err(@lang.GqlError::msg("Document contains no operations"))
  }
  let chosen = match operation_name {
    None =>
      if ops.length() == 1 {
        ops[0]
      } else {
        return Err(
          @lang.GqlError::msg(
            "Must provide operation name if query contains multiple operations",
          ),
        )
      }
    Some(name) => {
      let mut found : @lang.OperationDefinition? = None
      for op in ops {
        if op.name is Some(n) && n == name {
          found = Some(op)
        }
      }
      match found {
        Some(op) => op
        None =>
          return Err(
            @lang.GqlError::msg("Unknown operation named '" + name + "'"),
          )
      }
    }
  }
  let root_type = match chosen.operation {
    Query => schema.query
    Mutation =>
      match schema.mutation {
        Some(m) => m
        None =>
          return Err(
            @lang.GqlError::at(
              "Schema is not configured for mutations",
              chosen.pos,
            ),
          )
      }
    Subscription =>
      match schema.subscription {
        Some(s) => s
        None =>
          return Err(
            @lang.GqlError::at(
              "Schema is not configured for subscriptions",
              chosen.pos,
            ),
          )
      }
  }
  Ok({ operation: chosen, root_type, })
}

///|
/// Coerce an operation's variable values: use the request-supplied value when
/// present, else the variable's default, else null.
///
/// `errors` collects the request errors §6.1.2 requires — a non-null variable with
/// no value, or `null` given for one. A caller that finds it non-empty must answer
/// with errors and no `data`, because execution never started. Without this a
/// missing `$id: ID!` reached the resolver as null and the request looked like it
/// had run.
fn coerce_variables(
  op : @lang.OperationDefinition,
  supplied : Map[String, Json],
  fragments : Map[String, @lang.FragmentDefinition],
  errors~ : Array[@lang.GqlError] = [],
) -> Map[String, Json] {
  let coerced : Map[String, Json] = Map([])
  // A throwaway executor is used only for default-value literal coercion, which
  // never dereferences a variable (defaults are constant).
  let tmp = {
    schema: @schema.Schema::new(),
    resolvers: Resolvers::new(),
    fragments,
    variables: Map([]),
    ctx: Json::null(),
    errors: [],
    pending: [],
    ids: [0],
  }
  for vd in op.variable_definitions {
    let required = vd.typ is NonNullType(_)
    match supplied.get(vd.variable) {
      Some(v) => {
        if required && v is Null {
          errors.push(
            @lang.GqlError::at(
              "Variable '$" +
              vd.variable +
              "' of non-null type must not be null.",
              vd.pos,
            ),
          )
        }
        coerced[vd.variable] = v
      }
      None =>
        match vd.default_value {
          Some(dv) => coerced[vd.variable] = tmp.value_to_json(dv)
          None =>
            if required {
              errors.push(
                @lang.GqlError::at(
                  "Variable '$" +
                  vd.variable +
                  "' of required type was not provided.",
                  vd.pos,
                ),
              )
            }
        }
    }
  }
  coerced
}

///|
/// Assemble the final `{ errors?, data?, extensions? }` response object. `data`
/// is omitted for request-level failures (no execution began) and included
/// (possibly null) once execution starts; `errors` is omitted when empty, and so
/// is the server's `extensions` map (§7.1, the entry reserved for whatever a
/// server wants to say alongside the result — timings, a trace id, a cache hint).
pub fn build_response(
  data : Json?,
  errors : Array[@lang.GqlError],
  extensions~ : Map[String, Json] = Map([]),
) -> Json {
  let entries : Array[(String, Json)] = []
  match data {
    Some(d) => entries.push(("data", d))
    None => ()
  }
  if errors.length() > 0 {
    let arr : Array[Json] = []
    for e in errors {
      arr.push(e.to_json())
    }
    entries.push(("errors", Json(arr)))
  }
  if !extensions.is_empty() {
    entries.push(("extensions", Json(extensions)))
  }
  jobj(entries)
}

///|
/// Build a fresh per-request executor state with an empty error list. `ids` is the
/// id counter of the request this state belongs to; a sub-executor passes its
/// parent's cell so the ids it hands out continue the request's numbering.
fn Exec::state(
  schema : @schema.Schema,
  resolvers : Resolvers,
  fragments : Map[String, @lang.FragmentDefinition],
  variables : Map[String, Json],
  ctx : Json,
  ids~ : Array[Int32] = [0],
) -> Exec {
  {
    schema,
    resolvers,
    fragments,
    variables,
    ctx,
    errors: [],
    pending: [],
    ids,
  }
}

///|
/// The id the next piece of postponed work takes.
fn Exec::take_id(self : Exec) -> String {
  let n = self.ids[0]
  self.ids[0] = n + 1
  n.to_string()
}

///|
/// Execute a top-level selection set against `root_type`, absorbing a `NullBubble`
/// that reaches the root into a null `data`.
fn Exec::run_root(
  self : Exec,
  root_type : @schema.ObjectType,
  selections : Array[@lang.Selection],
  root_value : Json,
) -> Json {
  self.execute_selection_set(root_type, selections, root_value, []) catch {
    NullBubble => Json::null()
  }
}

///|
/// Execute a GraphQL request end to end: parse `query`, validate it against
/// `schema`, select the operation, coerce variables, then walk the selection
/// set with `resolvers` — returning the `{ data, errors }` response as JSON.
///
/// `variables` supplies operation variable values, `operation_name` picks an
/// operation when the document has several, `root_value` seeds the root object,
/// `context` is threaded to every resolver, and `extensions` is the server's own
/// `extensions` entry on the response (§7.1), emitted when non-empty. The
/// function never raises: parse and validation failures yield an `errors`-only
/// response, and field errors are collected alongside partial `data`.
pub fn execute(
  schema : @schema.Schema,
  resolvers : Resolvers,
  query : String,
  variables~ : Map[String, Json] = Map([]),
  operation_name? : String,
  root_value~ : Json = Json::null(),
  context~ : Json = Json::null(),
  extensions~ : Map[String, Json] = Map([]),
) -> Json {
  let doc = @lang.parse(query) catch {
    e => return build_response(None, [@lang.refusal(e)], extensions~)
  }
  let verrors = @valid.validate(schema, doc)
  if verrors.length() > 0 {
    return build_response(None, verrors, extensions~)
  }
  let prepared = match select_operation(schema, doc, operation_name) {
    Ok(p) => p
    Err(e) => return build_response(None, [e], extensions~)
  }
  let fragments = @lang.collect_fragments(doc)
  let var_errors : Array[@lang.GqlError] = []
  let vars = coerce_variables(
    prepared.operation,
    variables,
    fragments,
    errors=var_errors,
  )
  if var_errors.length() > 0 {
    return build_response(None, var_errors, extensions~)
  }
  let exec = Exec::state(schema, resolvers, fragments, vars, context)
  let root_type = match schema.type_by_name(prepared.root_type) {
    Some(t) => t
    None =>
      return build_response(
        None,
        [
          @lang.GqlError::msg(
            "Root type '" + prepared.root_type + "' is not defined",
          ),
        ],
        extensions~,
      )
  }
  let data = exec.run_root(
    root_type,
    prepared.operation.selection_set,
    root_value,
  )
  build_response(Some(data), exec.errors, extensions~)
}

///|
/// Which kind of operation a request would run, chosen the way `execute`
/// chooses it. The server needs this before running anything: a subscription
/// goes over a socket, and GraphQL over HTTP refuses a mutation sent by GET.
pub fn operation_type(
  schema : @schema.Schema,
  doc : @lang.Document,
  operation_name : String?,
) -> Result[@lang.OperationType, @lang.GqlError] {
  select_operation(schema, doc, operation_name).map(p => p.operation.operation)
}
