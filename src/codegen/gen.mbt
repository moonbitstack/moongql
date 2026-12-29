///|
/// The function that turns a representation back into an entity. Its parameters
/// are read from the representation by their GraphQL names, and what it returns
/// says which entity it is for.
fn reference(
  out : Out,
  attr : @attribute.Attribute,
  name : String,
  params : Array[@gen.Param],
  returns : String?,
  raw : @syntax.Impl,
  file : String,
) -> Unit raise {
  let where_ = at(attr, file)
  ignore(reference_spec.bind(attr))
  let ty = returns.map(r => inner_option(r).unwrap_or(r)).unwrap_or("")
  guard out.entities.get(ty) is Some(entity) else {
    fail("\{where_}: `#gql.reference` returns a type with a `key`, not `\{ty}`")
  }
  if entity.resolve is Some(_) {
    fail("\{where_}: `\{ty}` has a reference function already")
  }
  let reads = []
  for param in params {
    guard param.name is Some(p) && param.pass is Positional else {
      fail("\{where_}: a reference function takes plain parameters")
    }
    reads.push("@moongql.read(rep, \{quoted(camel(p))})")
  }
  let call = "\{name}(\{reads.join(", ")})"
  let call = if raises(raw) {
    "\{call} catch { e => raise @moongql.field_error(e) }"
  } else {
    call
  }
  entity.resolve = Some("@moongql.ToGql::to_gql(\{call})")
}

///|
/// First pass: the annotated types, so that a field may name one declared
/// further down.
fn collect(decls : Array[@gen.Decl], out : Out) -> Unit raise {
  for decl in decls {
    match decl {
      Struct(name~, attrs~, file~, ..) =>
        match
          single(
            gql_attrs(attrs, file),
            ["gql.type", "gql.object", "gql.input"],
            "a struct",
            file,
          ) {
          Some(attr) => {
            let full = @attr.name_of(attr).unwrap_or("")
            let args = type_spec(full).bind(attr)
            let shape = if is_object_attr(full) { Object } else { Input }
            out.known.set(name, {
              name: args.str("name").unwrap_or(name),
              shape,
            })
          }
          None => ()
        }
      Enum(name~, attrs~, file~, ..) =>
        match
          single(
            gql_attrs(attrs, file),
            [
              "gql.enum", "gql.union", "gql.interface", "gql.one_of", "gql.scalar",
              "gql.directive",
            ],
            "an enum",
            file,
          ) {
          Some(attr) => {
            let full = @attr.name_of(attr).unwrap_or("")
            let args = enum_spec(full).bind(attr)
            out.known.set(name, {
              name: args.str("name").unwrap_or(name),
              shape: match full {
                "gql.union" => Union
                "gql.interface" => Interface
                _ => Enum
              },
            })
          }
          None => ()
        }
      _ => ()
    }
  }
}

///|
impl @gen.Generator for Gql with fn generate(_, decls) {
  let out : Out = {
    known: Map([]),
    field_types: Map([]),
    abstracts: [],
    scalars: Map([]),
    types: [],
    fields: [],
    impls: [],
    query: false,
    mutation: false,
    subscriptions: [],
    directives: [],
    entities: Map([]),
  }
  collect(decls, out)
  let abstracts = []
  let references = []
  for decl in decls {
    match decl {
      Struct(name~, fields~, attrs~, public~, file~, ..) => {
        guard out.known.get(name) is Some(known) else {
          for field in fields {
            if gql_attrs(field.attrs, file) is [first, ..] {
              fail(
                "\{at(first, file)}: `\{name}` has no `#gql.type` or `#gql.input`, so its fields take no `#gql.*`",
              )
            }
          }
          continue
        }
        let attr = gql_attrs(attrs, file)[0]
        let full = @attr.name_of(attr).unwrap_or("")
        let args = type_spec(full).bind(attr)
        let call = if known.shape == Object { "object" } else { "input" }
        let extra = labels(args, ["description"])
        if is_object_attr(full) && args.str("key") is Some(key) {
          out.entities[name] = {
            name: known.name,
            key,
            extended: args.bool("extended") is Some(true),
            external: [],
            resolve: None,
          }
        }
        if args.str("tag") is Some(tag) {
          out.directives.push(
            "federation.tag(\{quoted(known.name)}, name=\{quoted(tag)})",
          )
        }
        out.types.push(
          "let \{handle(name)} = schema.\{call}(\{[quoted(known.name), ..extra].join(", ")})",
        )
        record(out, name, known, fields, public, at(attr, file), file)
      }
      Enum(name~, public~, file~, raw~, ..) => {
        guard out.known.get(name) is Some(known) else { continue }
        let attr = gql_attrs(decl.attrs(), file)[0]
        if known.shape == Enum {
          let args = type_spec("gql.enum").bind(attr)
          enumeration(out, name, known, raw, args, public, at(attr, file))
        } else {
          abstracts.push((name, known, raw, attr, public, file))
        }
      }
      Func(owner~, name~, params~, returns~, is_async~, attrs~, file~, raw~, ..) => {
        let attr = match owner {
          Some(_) =>
            single(gql_attrs(attrs, file), ["gql.field"], "a method", file)
          None =>
            single(
              gql_attrs(attrs, file),
              ["gql.query", "gql.mutation", "gql.subscription", "gql.reference"],
              "a free function",
              file,
            )
        }
        guard attr is Some(attr) else { continue }
        if is_async {
          fail("\{at(attr, file)}: a moongql resolver is synchronous")
        }
        match owner {
          Some(ty) => {
            guard out.known.get(ty) is Some({ name: type_name, shape: Object, }) else {
              fail(
                "\{at(attr, file)}: `\{ty}` has no `#gql.type`, so its methods are no fields",
              )
            }
            guard params is [{ name: Some("self"), .. }, .. rest] else {
              fail("\{at(attr, file)}: a field method takes `self` first")
            }
            let args = field_spec.bind(attr)
            function_field(
              out,
              handle(ty),
              quoted(type_name),
              "\{ty}::\{name}",
              attr,
              args,
              name,
              rest,
              returns,
              raw,
              file,
              Some(ty),
            )
          }
          None => {
            let full = @attr.name_of(attr).unwrap_or("")
            if full == "gql.reference" {
              references.push((attr, name, params, returns, raw, file))
              continue
            }
            let args = root_spec(full).bind(attr)
            if full == "gql.subscription" {
              subscription_field(
                out, attr, args, name, params, returns, raw, file,
              )
              continue
            }
            let obj = if full == "gql.query" {
              out.query = true
              "gql_query"
            } else {
              out.mutation = true
              "gql_mutation"
            }
            function_field(
              out,
              obj,
              "\{obj}.name",
              name,
              attr,
              args,
              name,
              params,
              returns,
              raw,
              file,
              None,
            )
          }
        }
      }
      Other(..) => ()
    }
  }
  for found in references {
    let (attr, name, params, returns, raw, file) = found
    reference(out, attr, name, params, returns, raw, file)
  }
  for abs in abstracts {
    let (name, known, raw, attr, public, file) = abs
    let full = @attr.name_of(attr).unwrap_or("")
    abstract_type(
      out,
      name,
      known,
      raw,
      enum_spec(full).bind(attr),
      public,
      at(attr, file),
    )
  }
  schema_first(decls, out)
  if out.types.is_empty() &&
    out.fields.is_empty() &&
    out.subscriptions.is_empty() {
    return @quote.join([])
  }
  let setup = []
  for scalar in out.scalars.keys() {
    setup.push(
      "if schema.scalar_by_name(\{quoted(scalar)}) is None { schema.scalar(\{quoted(scalar)}) }",
    )
  }
  setup.append(out.types)
  setup.append(out.abstracts)
  if out.query {
    setup.push(
      "let gql_query = match schema.type_by_name(schema.query) { Some(t) => t; None => schema.object(schema.query) }",
    )
  }
  if out.mutation {
    setup.push(
      (
        $|let gql_mutation = match schema.mutation {
        $|  Some(n) => match schema.type_by_name(n) { Some(t) => t; None => schema.object(n) }
        $|  None => { schema.set_mutation("Mutation"); schema.object("Mutation") }
        $|}
      ),
    )
  }
  setup.append(out.fields)
  let sections = [
    (
      $|pub fn register(schema : @moongql.Schema, resolvers : @moongql.Resolvers) -> Unit {
      $|  \{setup.join("\n")}
      $|}
    ),
  ]
  if !out.subscriptions.is_empty() {
    sections.push(
      (
        $|pub fn register_subscriptions(schema : @moongql.Schema, resolvers : @moongql.Resolvers, subscribers : @moongql.Subscribers) -> Unit {
        $|  let gql_subscription = match schema.subscription {
        $|    Some(n) => match schema.type_by_name(n) { Some(t) => t; None => schema.object(n) }
        $|    None => { schema.set_subscription("Subscription"); schema.object("Subscription") }
        $|  }
        $|  \{out.subscriptions.join("\n")}
        $|}
      ),
    )
  }
  if !out.entities.is_empty() || !out.directives.is_empty() {
    let calls = []
    for _, entity in out.entities {
      let parts = [
        "name=\{quoted(entity.name)}",
        "key=\{quoted(entity.key)}",
        "resolve=(rep, _) => \{entity.resolve.unwrap_or("rep")}",
      ]
      if entity.extended {
        parts.push("extends=true")
      }
      if !entity.external.is_empty() {
        parts.push("external=[\{entity.external.map(quoted).join(", ")}]")
      }
      calls.push("federation.entity(\{parts.join(", ")})")
    }
    calls.append(out.directives)
    sections.push(
      (
        $|pub fn register_federation(federation : @moongql.Federation) -> Unit {
        $|  \{calls.join("\n")}
        $|}
      ),
    )
  }
  sections.append(out.impls)
  @quote.items(sections.join("\n\n")).render()
}
