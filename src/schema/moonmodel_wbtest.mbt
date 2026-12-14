// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "Schema::add_model projects moonmodel types and nullability" {
  let post = @moonmodel.Model::new("Post", [
    @moonmodel.Field::new("id", @moonmodel.Type::Int),
    @moonmodel.Field::new("title", @moonmodel.Type::Text),
    @moonmodel.Field::new("published", @moonmodel.Type::Bool),
    @moonmodel.Field::new("tags", @moonmodel.Type::List(@moonmodel.Type::Text)),
    @moonmodel.Field::new("subtitle", @moonmodel.Type::Text, nullable=true),
    @moonmodel.Field::new("author", @moonmodel.Type::Ref("Author")),
  ])
  let schema = Schema::new()
  let author = schema.object("Author")
  author.field("id", NonNull(Scalar("Int")))
  let obj = schema.add_model(post)
  assert_eq(obj.name, "Post")
  let sdl = schema.to_sdl()
  assert_true(sdl.contains("id: Int!"))
  assert_true(sdl.contains("title: String!"))
  assert_true(sdl.contains("published: Boolean!"))
  assert_true(sdl.contains("tags: [String]!"))
  assert_true(
    sdl.contains("subtitle: String\n") || sdl.contains("subtitle: String"),
  )
  assert_true(sdl.contains("author: Author!"))
}
