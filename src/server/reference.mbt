// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// The schema reference: what the endpoint knows, written down. A `GET` on the
/// endpoint serves it when the `Ide` is `reference`.
///
/// It is rendered from the schema the application holds, not from JSON the page
/// fetches: the types, their fields, the arguments each field takes, the
/// descriptions and the deprecations are already in memory, so the page is one
/// string with nothing to load. That is the difference between this and the four
/// IDEs beside it — they run operations, this one is read.
///
/// The page is the same material as the SDL, arranged for a reader: the root
/// types first, then every other type grouped by kind, each type a section with
/// an anchor a link can point at.

///|
/// Escape the five characters that would otherwise end a text run or an
/// attribute early.
fn html_escape(text : String) -> String {
  let out = StringBuilder()
  for ch in text {
    match ch {
      '<' => out.write_string("&lt;")
      '>' => out.write_string("&gt;")
      '&' => out.write_string("&amp;")
      '"' => out.write_string("&quot;")
      '\'' => out.write_string("&#39;")
      _ => out.write_char(ch)
    }
  }
  out.to_string()
}

///|
/// A link to a type's section, or the name as text when the schema does not
/// declare the type (a built-in scalar, mostly).
fn type_link(schema : @schema.Schema, name : String) -> String {
  let known = schema.type_by_name(name) is Some(_) ||
    schema.enum_by_name(name) is Some(_) ||
    schema.union_by_name(name) is Some(_) ||
    schema.scalar_by_name(name) is Some(_)
  if known {
    "<a class=\"t\" href=\"#" +
    html_escape(name) +
    "\">" +
    html_escape(name) +
    "</a>"
  } else {
    "<span class=\"t\">" + html_escape(name) + "</span>"
  }
}

///|
/// A type as the SDL would write it — `[User!]!` — with every named part a link
/// and the brackets carried as punctuation, so a reader can click into the type
/// a field returns.
fn type_ref_html(schema : @schema.Schema, t : @schema.GqlType) -> String {
  match t {
    Scalar(name) => type_link(schema, name)
    Named(name) => type_link(schema, name)
    NonNull(inner) =>
      type_ref_html(schema, inner) + "<span class=\"p\">!</span>"
    ListOf(inner) =>
      "<span class=\"p\">[</span>" +
      type_ref_html(schema, inner) +
      "<span class=\"p\">]</span>"
  }
}

///|
/// The fields of an object, interface or input type: one row each, with the
/// arguments a field takes spelled out under its name.
fn fields_html(
  schema : @schema.Schema,
  fields : Array[@schema.Field],
) -> String {
  if fields.is_empty() {
    return "<p class=\"empty\">No fields.</p>"
  }
  let out = StringBuilder()
  out.write_string("<div class=\"fields\">")
  for f in fields {
    out.write_string("<div class=\"field\">")
    out.write_string("<div class=\"sig\"><span class=\"fname\">")
    out.write_string(html_escape(f.name))
    out.write_string("</span>")
    if !f.args.is_empty() {
      out.write_string("<span class=\"args\">(")
      let mut first = true
      for a in f.args {
        if !first {
          out.write_string("<span class=\"p\">, </span>")
        }
        first = false
        out.write_string("<span class=\"aname\">")
        out.write_string(html_escape(a.0))
        out.write_string("</span><span class=\"p\">: </span>")
        out.write_string(type_ref_html(schema, a.1))
        match f.arg_defaults.get(a.0) {
          Some(d) => {
            out.write_string("<span class=\"p\"> = </span><span class=\"def\">")
            out.write_string(html_escape(@moonjson.dumps(d)))
            out.write_string("</span>")
          }
          None => ()
        }
      }
      out.write_string(")</span>")
    }
    out.write_string("<span class=\"p\">: </span>")
    out.write_string(type_ref_html(schema, f.typ))
    out.write_string("</div>")
    match f.description {
      Some(d) =>
        out.write_string("<div class=\"desc\">" + html_escape(d) + "</div>")
      None => ()
    }
    match f.deprecation_reason {
      Some(reason) =>
        out.write_string(
          "<div class=\"dep\">Deprecated: " + html_escape(reason) + "</div>",
        )
      None => ()
    }
    out.write_string("</div>")
  }
  out.write_string("</div>")
  out.to_string()
}

///|
/// One directive's section: where a document may write it, the arguments it takes
/// with their defaults, and what it is for. The anchor carries the `@`, so a
/// link into the page names the directive the way a document would.
fn directive_section(
  schema : @schema.Schema,
  d : @schema.DirectiveDef,
) -> String {
  let body = StringBuilder()
  body.write_string("<p class=\"impl\">Locations: ")
  let mut first = true
  for loc in d.locations {
    if !first {
      body.write_string("<span class=\"p\"> \u{b7} </span>")
    }
    first = false
    body.write_string("<code>" + html_escape(loc) + "</code>")
  }
  if d.is_repeatable {
    body.write_string(
      "<span class=\"p\"> \u{b7} </span><code>repeatable</code>",
    )
  }
  body.write_string("</p>")
  if d.args.is_empty() {
    body.write_string("<p class=\"empty\">No arguments.</p>")
  } else {
    body.write_string("<div class=\"fields\">")
    for a in d.args {
      body.write_string(
        "<div class=\"field\"><div class=\"sig\"><span class=\"aname\">",
      )
      body.write_string(html_escape(a.0))
      body.write_string("</span><span class=\"p\">: </span>")
      body.write_string(type_ref_html(schema, a.1))
      match d.arg_defaults.get(a.0) {
        Some(v) => {
          body.write_string("<span class=\"p\"> = </span><span class=\"def\">")
          body.write_string(html_escape(@moonjson.dumps(v)))
          body.write_string("</span>")
        }
        None => ()
      }
      body.write_string("</div></div>")
    }
    body.write_string("</div>")
  }
  type_section(
    schema,
    "@" + d.name,
    "DIRECTIVE",
    d.description,
    [],
    body.to_string(),
    anchor="directive-" + d.name,
  )
}
