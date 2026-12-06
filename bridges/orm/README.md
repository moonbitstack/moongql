# moongql-orm

Driver-agnostic ORM and SQL projection bridge for [`moonbitstack/moongql`](https://github.com/moonbitstack/moongql).

Pass any `@moondb.Driver` factory (for example `@moonsqlite.SqliteDriver::open("blog.db")`) to `Database::new`, then project selected fields in a resolver:

```moonbit
pub fn[D : @moondb.Driver] register_posts(db : @orm.Database[D]) -> @moongql.Resolvers {
  let res = @moongql.Resolvers::new()
  res.field("Query", "posts", fn(info) {
    Json(db.select(info, "posts", ["id", "title", "views", "author_id"], keep=["author_id"]))
  })
  res
}
```

To avoid N+1 queries on nested fields, attach child records in a single statement:

```moonbit
pub fn[D : @moondb.Driver] register_posts_with_authors(
  db : @orm.Database[D],
) -> @moongql.Resolvers {
  let res = @moongql.Resolvers::new()
  res.field("Query", "posts", fn(info) {
    let rows = db.select(info, "posts", ["id", "title", "author_id"], keep=["author_id"])
    Json(db.attach(rows, "author", "authors", ["id", "name"], parent_key="author_id"))
  })
  res
}
```
