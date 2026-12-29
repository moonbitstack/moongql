// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// The conformance driver: a schema served by `graphql_app` and `graphql_ws_app`,
/// reached through one JSON line pair per step.
///
/// A specification audit, a reference executor and a protocol client all want to
/// talk to a server, and all of them are written in JavaScript. This program is
/// the server side of that conversation, with the ASGI seam as its edge: it reads
/// the scope and the events a server would hand an application, and prints the
/// events the application hands back. Nothing is re-implemented — the bytes that
/// come out are the ones `graphql_app` produced.
///
///     {"op":"http","method":"POST","path":"/graphql","headers":[["accept","application/json"]],"body":"{\"query\":\"{ hello }\"}"}
///     {"op":"http_start","status":200,"headers":[[...]]}
///     {"op":"http_body","body":"{\"data\":{\"hello\":\"hello\"}}","more":false}
///     {"op":"end"}

///|
/// A person, the object most of the schema is about.
fn user(id : String, name : String, age : Int32, role : String) -> Json {
  friend_of(id, name, age, role, [])
}

///|
/// The same person with the friends the fixture gives them. The reference schema
/// the audits compare against says Alice has one friend and the other two have
/// none, so this one says it too: a streamed `friends` is only worth replaying if
/// both sides stream the same list.
fn friend_of(
  id : String,
  name : String,
  age : Int32,
  role : String,
  friends : Array[Json],
) -> Json {
  let m : Map[String, Json] = Map([])
  m["__typename"] = Json("User")
  m["id"] = Json(id)
  m["name"] = Json(name)
  m["age"] = Json(age)
  m["role"] = Json(role)
  m["friends"] = Json(friends)
  Json(m)
}

///|
/// The three people the schema knows, in id order: Alice, who knows Bob; Bob; and
/// Cara, who knows nobody.
fn people() -> Array[Json] {
  let bob = user("2", "Bob", 25, "GUEST")
  [
    friend_of("1", "Alice", 30, "ADMIN", [bob]),
    bob,
    user("3", "Cara", 41, "ADMIN"),
  ]
}

///|
/// The book the union's other arm returns.
fn dune() -> Json {
  let m : Map[String, Json] = Map([])
  m["__typename"] = Json("Book")
  m["title"] = Json("Dune")
  m["isbn"] = Json("9780441013593")
  Json(m)
}

///|
/// The schema the conformance scripts exercise: objects, an interface, a union, an
/// enum, arguments with defaults, a nullable field that fails, a mutation and a
/// subscription.
fn shop() -> @schema.Schema {
  let s = @schema.Schema::new()
  let q = s.object("Query")
  q.field("hello", NonNull(Scalar("String")))
  q.field_args("user", [("id", NonNull(Scalar("ID")))], @schema.Named("User"))
  q.field_args(
    "users",
    [("first", Scalar("Int"))],
    NonNull(ListOf(NonNull(Named("User")))),
    defaults=[("first", Json(3))],
  )
  q.field_args("node", [("id", NonNull(Scalar("ID")))], Named("Node"))
  q.field_args(
    "search",
    [("text", NonNull(Scalar("String")))],
    NonNull(ListOf(NonNull(Named("SearchResult")))),
  )
  q.field("fail", Scalar("String"))
  let node = s.interface("Node")
  node.field("id", NonNull(Scalar("ID")))
  let u = s.object("User")
  u.implements("Node")
  u.field("id", NonNull(Scalar("ID")))
  u.field("name", NonNull(Scalar("String")))
  u.field("age", Scalar("Int"))
  u.field("role", NonNull(Named("Role")))
  u.field("friends", NonNull(ListOf(NonNull(Named("User")))))
  let b = s.object("Book")
  b.field("title", NonNull(Scalar("String")))
  b.field("isbn", NonNull(Scalar("String")))
  s.enum_("Role", ["ADMIN", "GUEST"])
  s.union("SearchResult", ["User", "Book"])
  let m = s.object("Mutation")
  m.field_args(
    "addUser",
    [("name", NonNull(Scalar("String")))],
    NonNull(Named("User")),
  )
  m.field("boom", Scalar("String"))
  s.set_mutation("Mutation")
  let sub = s.object("Subscription")
  sub.field_args("tick", [("times", Scalar("Int"))], NonNull(Named("Tick")), defaults=[
    ("times", Json(3)),
  ])
  let t = s.object("Tick")
  t.field("n", NonNull(Scalar("Int")))
  s.set_subscription("Subscription")
  s
}

///|
/// The resolvers that stand behind `shop()`. The data is fixed, so a reference
/// implementation can be asked the same questions and answer the same way.
fn resolvers() -> @exec.Resolvers {
  let r = @exec.Resolvers::new()
  r.field("Query", "hello", fn(_info) { Json("hello") })
  r.field("Query", "user", fn(info) -> Json raise @exec.FieldError {
    let id : String = info.read("id")
    for p in people() {
      if p is Object(m) && m.get("id") == Some(Json(id)) {
        return Json(m)
      }
    }
    Json::null()
  })
  r.field("Query", "users", fn(info) -> Json raise @exec.FieldError {
    let first : Int32? = info.read("first")
    let n = first.unwrap_or(3)
    let out : Array[Json] = []
    for i, p in people() {
      if i < n {
        out.push(p)
      }
    }
    Json(out)
  })
  r.field("Query", "node", fn(info) -> Json raise @exec.FieldError {
    let id : String = info.read("id")
    for p in people() {
      if p is Object(m) && m.get("id") == Some(Json(id)) {
        return Json(m)
      }
    }
    Json::null()
  })
  r.field("Query", "search", fn(_info) { Json([people()[0], dune()]) })
  r.field("Query", "fail", fn(_info) { Json::null() })
  r.field("Mutation", "addUser", fn(info) -> Json raise @exec.FieldError {
    let name : String = info.read("name")
    Json(user("99", name, 0, "GUEST"))
  })
  r.field_async("Mutation", "boom", async fn(_info) {
    @async.pause()
    raise @exec.FieldError("boom")
  })
  r
}
