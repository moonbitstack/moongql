// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
impl @moondb.AsyncDriver for Fake with fn query(self, sql, params) {
  self.sql.push(sql)
  self.answer(sql, params)
}

///|
impl @moondb.AsyncDriver for Fake with fn execute(self, sql, params) {
  self.sql.push(sql)
  self.answer(sql, params) |> ignore
  { rows_affected: 1L, last_insert_id: 1L, }
}

///|
impl @moondb.AsyncDriver for Fake with fn begin(_self) {

}

///|
impl @moondb.AsyncDriver for Fake with fn commit(_self) {

}

///|
impl @moondb.AsyncDriver for Fake with fn rollback(_self) {

}

///|
impl @moondb.AsyncDriver for Fake with fn close(_self) {

}

///|
impl @moondb.AsyncDriver for Fake with fn ping(_self) {
  true
}

///|
async test "AsyncDatabase projects selected columns and wraps errors" {
  let fake = Fake::new()
  async fn open_conn() -> Fake raise @moondb.DbError {
    @async.pause()
    if false {
      raise @moondb.QueryError("unreachable")
    }
    fake
  }

  let pool = @apool.AsyncPool::new(open_conn)
  let db = AsyncDatabase::new(pool)
  let info = info_of(["id", "title"])
  let rows = db.select(info, "posts", ["id", "title", "author_id"])
  assert_eq(rows.length(), 3)
  assert_eq(db.issued(), 1)
  assert_eq(fake.sql[0], "SELECT id, title FROM posts")
  let one = db.select_one(info, "posts", ["id", "title"], predicate="id = ?", params=[
    @moondb.Text("p2"),
  ])
  assert_true(one is Some(_))
  assert_eq(db.issued(), 2)
  fake.broken = true
  let err : Result[Array[Json], @exec.FieldError] = Ok(
    db.select(info, "authors", ["id", "name"]),
  ) catch {
    e => Err(e)
  }
  assert_true(err is Err(_))
  pool.close_all()
}
