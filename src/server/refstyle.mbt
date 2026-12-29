///|
/// The documentation page for `schema`, served at `endpoint`.
pub fn reference_html(
  schema : @schema.Schema,
  endpoint~ : String = "/graphql",
) -> String {
  let objects : Array[@schema.ObjectType] = []
  let interfaces : Array[@schema.ObjectType] = []
  let inputs : Array[@schema.ObjectType] = []
  let mut field_count = 0
  for t in schema.types {
    field_count = field_count + t.fields.length()
    match t.kind {
      @schema.Object => objects.push(t)
      @schema.Interface => interfaces.push(t)
      @schema.Input => inputs.push(t)
    }
  }
  let directives = schema.all_directives()
  let out = StringBuilder()
  out.write_string("<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n")
  out.write_string("<meta charset=\"utf-8\" />\n")
  out.write_string(
    "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\" />\n",
  )
  out.write_string("<title>Schema reference</title>\n")
  out.write_string(
    "<link rel=\"icon\" href=\"data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 32 32'%3E%3Crect x='3.5' y='3.5' width='25' height='25' fill='none' stroke='%23c9a84c' stroke-width='1'/%3E%3Crect x='7.5' y='7.5' width='17' height='17' fill='none' stroke='%23c9a84c' stroke-width='.6' opacity='.6'/%3E%3Ccircle cx='16' cy='16' r='4' fill='%23e9e3d4'/%3E%3C/svg%3E\" />\n",
  )
  out.write_string(
    "<link rel=\"preconnect\" href=\"https://fonts.googleapis.com\" />\n<link rel=\"preconnect\" href=\"https://fonts.gstatic.com\" crossorigin />\n",
  )
  out.write_string(
    "<link href=\"https://fonts.googleapis.com/css2?family=Cinzel:wght@400;500&family=Cormorant+Garamond:wght@400;500&family=Inter:wght@300;400;500&family=JetBrains+Mono:wght@400;500&display=swap\" rel=\"stylesheet\" />\n",
  )
  out.write_string(reference_style())
  out.write_string("</head>\n<body>\n")
  out.write_string("<header class=\"top\">\n")
  out.write_string("<div class=\"mark\">MoonQL<b>Schema reference</b></div>\n")
  out.write_string(
    "<div class=\"endpoint\">" + html_escape(endpoint) + "</div>\n",
  )
  out.write_string(
    "<form onsubmit=\"return false\"><input id=\"q\" type=\"search\" placeholder=\"Filter types\" aria-label=\"Filter types\" autocomplete=\"off\" /></form>\n",
  )
  out.write_string("</header>\n<div class=\"shell\">\n")

  // The rail: the root types first, because they are what a caller starts from,
  // then everything else by kind.
  out.write_string("<nav class=\"rail scroll\">\n")
  let groups : Array[(String, Array[String])] = []
  let roots : Array[String] = root_names(schema)
  if !roots.is_empty() {
    groups.push(("Root", roots))
  }
  let names : Array[String] = []
  for t in objects {
    names.push(t.name)
  }
  if !names.is_empty() {
    groups.push(("Objects", dict_order(names)))
  }
  let ifaces : Array[String] = []
  for t in interfaces {
    ifaces.push(t.name)
  }
  if !ifaces.is_empty() {
    groups.push(("Interfaces", dict_order(ifaces)))
  }
  let unions : Array[String] = []
  for u in schema.unions {
    unions.push(u.name)
  }
  if !unions.is_empty() {
    groups.push(("Unions", dict_order(unions)))
  }
  let enums : Array[String] = []
  for e in schema.enums {
    enums.push(e.name)
  }
  if !enums.is_empty() {
    groups.push(("Enums", dict_order(enums)))
  }
  let scalars : Array[String] = []
  for s in schema.scalars {
    scalars.push(s.name)
  }
  if !scalars.is_empty() {
    groups.push(("Scalars", dict_order(scalars)))
  }
  let in_names : Array[String] = []
  for t in inputs {
    in_names.push(t.name)
  }
  if !in_names.is_empty() {
    groups.push(("Input objects", dict_order(in_names)))
  }
  if !directives.is_empty() {
    groups.push(("Directives", []))
  }
  for group in groups {
    out.write_string(
      "<div class=\"group\"><h3>" + html_escape(group.0) + "</h3>",
    )
    if group.0 == "Directives" {
      for d in directives {
        out.write_string(
          "<a href=\"#directive-" +
          html_escape(d.name) +
          "\" data-name=\"@" +
          html_escape(d.name.to_lower()) +
          "\">@" +
          html_escape(d.name) +
          "</a>",
        )
      }
      out.write_string("</div>")
      continue
    }
    for name in group.1 {
      out.write_string(
        "<a href=\"#" +
        html_escape(name) +
        "\" data-name=\"" +
        html_escape(name.to_lower()) +
        "\">" +
        html_escape(name) +
        "</a>",
      )
    }
    out.write_string("</div>")
  }
  out.write_string("</nav>\n<main class=\"doc\">\n")

  out.write_string("<div class=\"lede-block\">")
  out.write_string("<h1>Everything this endpoint answers</h1>")
  out.write_string(
    "<p>A rendering of the schema the server holds, in the order a caller works through it. Fields link to the type they return, their arguments carry their defaults, and deprecated ones say so; the directives a document may write come last. The same material is available as SDL from the schema itself.</p>",
  )
  out.write_string("</div>")
  out.write_string("<div class=\"counts\">")
  out.write_string(
    "<div>Types<b>" +
    (objects.length() +
    interfaces.length() +
    inputs.length() +
    schema.enums.length() +
    schema.unions.length() +
    schema.scalars.length()).to_string() +
    "</b></div>",
  )
  out.write_string("<div>Fields<b>" + field_count.to_string() + "</b></div>")
  out.write_string(
    "<div>Enums<b>" + schema.enums.length().to_string() + "</b></div>",
  )
  out.write_string(
    "<div>Unions<b>" + schema.unions.length().to_string() + "</b></div>",
  )
  out.write_string(
    "<div>Directives<b>" + directives.length().to_string() + "</b></div>",
  )
  out.write_string("</div>\n")

  // The root types, each with its fields.
  for name in roots {
    match schema.type_by_name(name) {
      Some(t) =>
        out.write_string(
          type_section(
            schema,
            t.name,
            "ROOT",
            t.description,
            t.interfaces,
            fields_html(schema, t.fields),
          ),
        )
      None => ()
    }
  }
  for t in sorted_objects(objects) {
    if roots.contains(t.name) {
      continue
    }
    out.write_string(
      type_section(
        schema,
        t.name,
        "OBJECT",
        t.description,
        t.interfaces,
        fields_html(schema, t.fields),
      ),
    )
  }
  for t in sorted_objects(interfaces) {
    out.write_string(
      type_section(
        schema,
        t.name,
        "INTERFACE",
        t.description,
        t.interfaces,
        fields_html(schema, t.fields),
      ),
    )
  }
  for u in schema.unions {
    let body = StringBuilder()
    body.write_string("<div class=\"values\">")
    for m in u.members {
      body.write_string("<code>" + type_link(schema, m) + "</code>")
    }
    body.write_string("</div>")
    out.write_string(
      type_section(schema, u.name, "UNION", u.description, [], body.to_string()),
    )
  }
  for e in schema.enums {
    let body = StringBuilder()
    body.write_string("<div class=\"values\">")
    for v in e.values {
      body.write_string("<code>" + html_escape(v) + "</code>")
    }
    body.write_string("</div>")
    for v in e.values {
      match e.value_descriptions.get(v) {
        Some(d) =>
          body.write_string(
            "<div class=\"field\"><div class=\"sig\"><span class=\"aname\">" +
            html_escape(v) +
            "</span></div><div class=\"desc\">" +
            html_escape(d) +
            "</div></div>",
          )
        None => ()
      }
    }
    out.write_string(
      type_section(schema, e.name, "ENUM", e.description, [], body.to_string()),
    )
  }
  for t in sorted_objects(inputs) {
    out.write_string(
      type_section(
        schema,
        t.name,
        "INPUT OBJECT",
        t.description,
        [],
        fields_html(schema, t.fields),
      ),
    )
  }
  for s in schema.scalars {
    let body = match s.spec_url {
      Some(u) =>
        "<p class=\"impl\">Specification: <a href=\"" +
        html_escape(u) +
        "\">" +
        html_escape(u) +
        "</a></p>"
      None => ""
    }
    out.write_string(
      type_section(schema, s.name, "SCALAR", s.description, [], body),
    )
  }
  for d in directives {
    out.write_string(directive_section(schema, d))
  }
  out.write_string(
    "<footer class=\"foot\">query " +
    html_escape(schema.query) +
    root_note(schema) +
    "</footer>",
  )
  out.write_string("</main>\n</div>\n")
  out.write_string(reference_script())
  out.write_string("</body>\n</html>\n")
  out.to_string()
}

///|
/// Names in dictionary order, the way the rail is meant to read.
fn dict_order(names : Array[String]) -> Array[String] {
  let out = names.copy()
  out.sort_by(fn(a, b) { a.compare(b) })
  out
}

///|
/// The names of the three root types that exist, in the order a document
/// addresses them.
fn root_names(schema : @schema.Schema) -> Array[String] {
  let out : Array[String] = [schema.query]
  match schema.mutation {
    Some(m) => out.push(m)
    None => ()
  }
  match schema.subscription {
    Some(s) => out.push(s)
    None => ()
  }
  out
}

///|
/// The mutation and subscription roots the schema also declares, spelled out
/// under the query root's name.
fn root_note(schema : @schema.Schema) -> String {
  let out = StringBuilder()
  match schema.mutation {
    Some(m) => out.write_string(" · mutation " + html_escape(m))
    None => ()
  }
  match schema.subscription {
    Some(s) => out.write_string(" · subscription " + html_escape(s))
    None => ()
  }
  out.to_string()
}

///|
/// Object types in dictionary order, the order the sections are written in.
fn sorted_objects(
  types : Array[@schema.ObjectType],
) -> Array[@schema.ObjectType] {
  let out = types.copy()
  out.sort_by(fn(a, b) { a.name.compare(b.name) })
  out
}

///|
/// The page a reference request is answered with when the application did not
/// hand over a schema: the same chrome, and one sentence saying so instead of a
/// documentation page with nothing in it.
fn missing_schema_page(endpoint : String) -> String {
  let out = StringBuilder()
  out.write_string("<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n")
  out.write_string("<meta charset=\"utf-8\" />\n")
  out.write_string(
    "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\" />\n",
  )
  out.write_string("<title>Schema reference</title>\n")
  out.write_string(reference_style())
  out.write_string(
    "</head>\n<body>\n<header class=\"top\"><div class=\"mark\">MoonQL",
  )
  out.write_string("<b>Schema reference</b></div><div class=\"endpoint\">")
  out.write_string(html_escape(endpoint))
  out.write_string(
    "</div></header>\n<main class=\"doc\"><div class=\"lede-block\">",
  )
  out.write_string("<h1>No schema to show</h1>")
  out.write_string(
    "<p>This page is rendered from the schema the application holds, and none was passed to it. Serving it through the application's own endpoint (<code>graphql_app</code> or <code>graphql_app_async</code>) supplies one.</p>",
  )
  out.write_string("</div></main>\n</body>\n</html>\n")
  out.to_string()
}
