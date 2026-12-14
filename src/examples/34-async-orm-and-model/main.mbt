///|
priv struct DemoDriver {}

///|
impl @moondb.AsyncDriver for DemoDriver with fn query(_self, _sql, _params) {
  [
    {
      columns: ["id", "title"],
      values: [@moondb.Int(1), @moondb.Text("Hello GraphQL")],
    },
  ]
}

///|
impl @moondb.AsyncDriver for DemoDriver with fn execute(_self, _sql, _params) {
  { rows_affected: 1L, last_insert_id: 1L, }
}

///|
impl @moondb.AsyncDriver for DemoDriver with fn begin(_self) {

}

///|
impl @moondb.AsyncDriver for DemoDriver with fn commit(_self) {

}

///|
impl @moondb.AsyncDriver for DemoDriver with fn rollback(_self) {

}

///|
impl @moondb.AsyncDriver for DemoDriver with fn close(_self) {

}

///|
async fn main {
  let model = @moonmodel.Model::new("Post", [
    @moonmodel.Field::new("id", @moonmodel.Type::Int),
    @moonmodel.Field::new("title", @moonmodel.Type::Text),
  ])
  let schema = @schema.Schema::new()
  schema.add_model(model) |> ignore
  async fn open_conn() -> DemoDriver raise @moondb.DbError {
    @async.pause()
    if false {
      raise @moondb.QueryError("unreachable")
    }
    DemoDriver::{ }
  }

  let pool = @apool.AsyncPool::new(open_conn)
  let db = @orm.AsyncDatabase::new(pool)
  let info : @exec.ResolveInfo = {
    parent: Json::null(),
    args: Map([]),
    ctx: Json::null(),
    field_name: "posts",
    selection: ["id", "title"],
    di_scope: None,
  }
  let rows = db.select(info, "posts", ["id", "title"])
  pool.close_all()
  println(
    "moongql 34-async-orm-and-model: fields=\{schema.types[0].fields.length()} rows=\{rows.length()}",
  )
}
