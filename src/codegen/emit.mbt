///|
/// An enum of constructors without payload, as a GraphQL enum.
fn enumeration(
  out : Out,
  name : String,
  known : Known,
  raw : @syntax.Impl,
  args : @attr.Args,
  public : Bool,
  where_ : String,
) -> Unit raise {
  guard raw is TopTypeDef({ components: Variant(constrs), .. }) else {
    fail("\{where_}: `#gql.enum` goes on an enum")
  }
  let names = []
  for c in constrs {
    if c.args is Some(_) {
      fail(
        "\{where_}: `\{name}::\{c.name.name}` carries a payload; a GraphQL enum value does not",
      )
    }
    names.push(c.name.name)
  }
  let extra = labels(args, ["description"])
  out.types.push(
    "schema.enum_(\{[quoted(known.name), "[\{names.map(quoted).join(", ")}]", ..extra].join(", ")})",
  )
  let writes = names.map(n => "\{n} => \{quoted(n)}")
  let reads = names.map(n => "String(\{quoted(n)}) => \{n}")
  let vis = if public { "pub " } else { "" }
  out.impls.push(
    (
      $|\{vis}impl @moongql.ToGql for \{name} with fn to_gql(self) {
      $|  match self {
      $|    \{writes.join("\n")}
      $|  }
      $|}
      $|
      $|\{vis}impl @moongql.FromGql for \{name} with fn from_gql(v) {
      $|  match v {
      $|    \{reads.join("\n")}
      $|    other => raise @moongql.FieldError::expected(\{quoted(known.name)}, other)
      $|  }
      $|}
    ),
  )
  if public {
    out.impls.push(extensions(name))
  }
}

///|
fn field_type(
  out : Out,
  owner : String,
  gql_name : String,
  args : Array[String],
  t : String,
) -> Unit {
  match out.field_types.get(owner) {
    Some(m) => m[gql_name] = (args, t)
    None => out.field_types[owner] = Map([(gql_name, (args, t))])
  }
}

///|
/// The struct a constructor wraps, when it wraps exactly one, by plain name.
fn payload(c : @syntax.ConstrDecl) -> String? {
  guard c.args is Some(args) && args.to_array() is [param] else { return None }
  match param.ty {
    Name(constr_id={ id: Ident(name~), .. }, tys~, ..) if tys.is_empty() =>
      Some(name)
    _ => None
  }
}

///|
/// An enum whose constructors each wrap one `#gql.type` struct, as a union of
/// those object types, or as an interface they implement with the fields
/// `field=` names. A value converts by its constructor, and back by the
/// `__typename` its object carries.
fn abstract_type(
  out : Out,
  name : String,
  known : Known,
  raw : @syntax.Impl,
  args : @attr.Args,
  public : Bool,
  where_ : String,
) -> Unit raise {
  let what = if known.shape == Union { "union" } else { "interface" }
  guard raw is TopTypeDef({ components: Variant(constrs), .. }) else {
    fail("\{where_}: `#gql.\{what}` goes on an enum")
  }
  let members = []
  for c in constrs {
    guard payload(c) is Some(ty) &&
      out.known.get(ty) is Some({ shape: Object, name: gql_name, }) else {
      fail(
        "\{where_}: `\{name}::\{c.name.name}` does not wrap one `#gql.type` struct",
      )
    }
    members.push((c.name.name, ty, gql_name))
  }
  if members.is_empty() {
    fail("\{where_}: `\{name}` has no members")
  }
  let extra = labels(args, ["description"])
  if known.shape == Union {
    out.abstracts.push(
      "schema.union(\{[quoted(known.name), "[\{members.map(m => quoted(m.2)).join(", ")}]", ..extra].join(", ")})",
    )
  } else {
    let fields = args.strs("field")
    if fields.is_empty() {
      fail("\{where_}: `#gql.interface` names at least one `field`")
    }
    let iface = handle(name)
    out.abstracts.push(
      "let \{iface} = schema.interface(\{[quoted(known.name), ..extra].join(", ")})",
    )
    for field in fields {
      let mut written = None
      for m in members {
        guard out.field_types.get(m.1).bind(f => f.get(field)) is Some(sig) else {
          fail("\{where_}: `\{m.1}` has no field `\{field}`")
        }
        match written {
          Some(w) if w != sig =>
            fail(
              "\{where_}: field `\{field}` is not the same in every member of `\{name}`",
            )
          _ => written = Some(sig)
        }
      }
      let (args, t) = written.unwrap()
      out.abstracts.push(
        if args.is_empty() {
          "\{iface}.field(\{quoted(field)}, \{t})"
        } else {
          "\{iface}.field_args(\{quoted(field)}, [\{args.join(", ")}], \{t})"
        },
      )
    }
    for m in members {
      out.abstracts.push("\{handle(m.1)}.implements(\{quoted(known.name)})")
    }
  }
  let writes = members.map(m => "\{m.0}(v) => @moongql.ToGql::to_gql(v)")
  let reads = members.map(m => {
    "{ \"__typename\": String(\{quoted(m.2)}), .. } => \{m.0}(@moongql.FromGql::from_gql(v))"
  })
  let vis = if public { "pub " } else { "" }
  out.impls.push(
    (
      $|\{vis}impl @moongql.ToGql for \{name} with fn to_gql(self) {
      $|  match self {
      $|    \{writes.join("\n")}
      $|  }
      $|}
      $|
      $|\{vis}impl @moongql.FromGql for \{name} with fn from_gql(v) {
      $|  match v {
      $|    \{reads.join("\n")}
      $|    other => raise @moongql.FieldError::expected(\{quoted(known.name)}, other)
      $|  }
      $|}
    ),
  )
  if public {
    out.impls.push(extensions(name))
  }
}

///|
fn is_info(ty : String) -> Bool {
  ty is ("ResolveInfo" | "@moongql.ResolveInfo" | "@exec.ResolveInfo")
}

///|
/// A function's parameters as GraphQL arguments and the call reading each
/// from `info`. `self` is passed in as `self_`.
fn call_of(
  out : Out,
  params : ArrayView[@gen.Param],
  where_ : String,
) -> (Array[String], Array[String]) raise {
  let gql_args = []
  let call = []
  for param in params {
    guard param.name is Some(name) && param.ty is Some(ty) else {
      fail("\{where_}: every parameter needs a name and a type")
    }
    if is_info(ty) {
      call.push(
        match param.pass {
          Positional => "info"
          Labelled => "\{name}=info"
          Optional | Defaulted => "\{name}?=Some(info)"
        },
      )
      continue
    }
    let gql_name = camel(name)
    let optional = param.pass is (Optional | Defaulted)
    let arg_ty = if optional && inner_option(ty) is None {
      ty + "?"
    } else {
      ty
    }
    guard graphql_type(arg_ty, out.known, None, out.scalars) is Some(t) else {
      fail("\{where_}: parameter `\{name}`: `\{ty}` has no GraphQL type")
    }
    if output_core(ty, out.known) is Some(o) {
      fail(
        "\{where_}: parameter `\{name}`: `\{o}` is an output type; an argument takes a `#gql.input` struct, an enum or a scalar",
      )
    }
    gql_args.push("(\{quoted(gql_name)}, \{t})")
    let read = "info.read(\{quoted(gql_name)})"
    call.push(
      match param.pass {
        Positional => read
        Labelled => "\{name}=\{read}"
        Optional | Defaulted => "\{name}?=\{read}"
      },
    )
  }
  (gql_args, call)
}

///|
/// Whether a function declares that it raises.
fn raises(raw : @syntax.Impl) -> Bool {
  match raw {
    TopFuncDef(fun_decl={ error_type: NoErrorType | Noraise(..), .. }, ..) =>
      false
    _ => true
  }
}

///|
/// The schema call and the resolver of one function field on `obj`, whose
/// type the resolver map knows as `owner`.
fn function_field(
  out : Out,
  obj : String,
  owner : String,
  target : String,
  attr : @attribute.Attribute,
  args : @attr.Args,
  name : String,
  params : ArrayView[@gen.Param],
  returns : String?,
  raw : @syntax.Impl,
  file : String,
  self_type : String?,
) -> Unit raise {
  let where_ = at(attr, file)
  let gql_name = args.str("name").unwrap_or(camel(name))
  guard returns is Some(r) && r != "Unit" else {
    fail("\{where_}: a GraphQL field returns a value")
  }
  guard graphql_type(r, out.known, args.str("kind"), out.scalars) is Some(t) else {
    fail("\{where_}: `\{r}` has no GraphQL type; give `kind=`")
  }
  let (gql_args, call) = call_of(out, params, where_)
  if self_type is Some(ty) {
    field_type(out, ty, gql_name, gql_args, t)
  }
  let extra = labels(args, ["deprecation_reason", "description"])
  out.fields.push(
    if gql_args.is_empty() {
      "\{obj}.field(\{[quoted(gql_name), t, ..extra].join(", ")})"
    } else {
      "\{obj}.field_args(\{[quoted(gql_name), "[\{gql_args.join(", ")}]", t, ..extra].join(", ")})"
    },
  )
  let call = match self_type {
    Some(_) => "\{target}(\{["self_", ..call].join(", ")})"
    None => "\{target}(\{call.join(", ")})"
  }
  let value = "@moongql.ToGql::to_gql(\{call})"
  let value = if raises(raw) {
    "\{value} catch { e => raise @moongql.field_error(e) }"
  } else {
    value
  }
  let guarded = guarded(args, value)
  let body = match self_type {
    Some(ty) =>
      "{ let self_ : \{ty} = @moongql.FromGql::from_gql(info.parent); \{guarded} }"
    None => guarded
  }
  let info = if self_type is Some(_) ||
    params.length() > 0 ||
    !args.strs("permission").is_empty() {
    "info"
  } else {
    "_"
  }
  out.fields.push(
    "resolvers.field(\{owner}, \{quoted(gql_name)}, \{info} => \{body})",
  )
}

///|
/// `value` behind the checks `permission` names, each a function of `ResolveInfo`.
fn guarded(args : @attr.Args, value : String) -> String {
  let checks = args.strs("permission").map(p => "\{p}(info)")
  if checks.is_empty() {
    value
  } else {
    "{ if !(\{checks.join(" && ")}) { raise @moongql.not_permitted() }; \{value} }"
  }
}

///|
/// A subscription root field: `Array[T]` is the events, each a `T`.
fn subscription_field(
  out : Out,
  attr : @attribute.Attribute,
  args : @attr.Args,
  name : String,
  params : ArrayView[@gen.Param],
  returns : String?,
  raw : @syntax.Impl,
  file : String,
) -> Unit raise {
  let where_ = at(attr, file)
  guard returns is Some(r) && inner_array(r) is Some(item) else {
    fail("\{where_}: a subscription returns its events, an `Array[T]`")
  }
  guard graphql_type(item, out.known, None, out.scalars) is Some(t) else {
    fail("\{where_}: `\{item}` has no GraphQL type")
  }
  let gql_name = args.str("name").unwrap_or(camel(name))
  let (gql_args, call) = call_of(out, params, where_)
  let extra = labels(args, ["deprecation_reason", "description"])
  let root = "gql_subscription"
  out.subscriptions.push(
    if gql_args.is_empty() {
      "\{root}.field(\{[quoted(gql_name), t, ..extra].join(", ")})"
    } else {
      "\{root}.field_args(\{[quoted(gql_name), "[\{gql_args.join(", ")}]", t, ..extra].join(", ")})"
    },
  )
  let events = "\{name}(\{call.join(", ")})"
  let events = if raises(raw) {
    "\{events} catch { e => raise @moongql.field_error(e) }"
  } else {
    events
  }
  let source = guarded(args, "(\{events}).map(e => @moongql.ToGql::to_gql(e))")
  let used = params.length() > 0 || !args.strs("permission").is_empty()
  let info = if used { "info" } else { "_" }
  out.subscriptions.push(
    "subscribers.field(\{root}.name, \{quoted(gql_name)}, \{info} => \{source})",
  )
  out.subscriptions.push(
    "resolvers.field(\{root}.name, \{quoted(gql_name)}, info => info.parent)",
  )
}
