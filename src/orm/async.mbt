// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// An async GraphQL database handle backed by `@apool.AsyncPool[D]`, executing
/// `@session.AsyncSession` operations and projected `SELECT` queries.
pub struct AsyncDatabase[D] {
  pool : @apool.AsyncPool[D]
  dialect : @query.DialectSpec
  mut issued : Int32
}

///|
/// Wrap an `@apool.AsyncPool[D]` as an `AsyncDatabase`.
pub fn[D] AsyncDatabase::new(
  pool : @apool.AsyncPool[D],
  dialect~ : @query.DialectSpec = @query.sqlite_spec,
) -> AsyncDatabase[D] {
  { pool, dialect, issued: 0, }
}

///|
/// The SQL dialect this database formats for.
pub fn[D] AsyncDatabase::dialect(self : AsyncDatabase[D]) -> @query.DialectSpec {
  self.dialect
}

///|
/// Count of `rows` / `execute` statements issued through this handle.
pub fn[D] AsyncDatabase::issued(self : AsyncDatabase[D]) -> Int32 {
  self.issued
}

///|
/// Run `f` inside an `@session.AsyncSession` checked out from the pool.
pub async fn[D : @moondb.AsyncDriver, R] AsyncDatabase::session(
  self : AsyncDatabase[D],
  f : async (@session.AsyncSession) -> R,
) -> R raise @exec.FieldError {
  let conn = self.pool.acquire() catch {
    e => raise @exec.FieldError(e.to_string())
  }
  let sess = @session.AsyncSession::new(conn, dialect=Some(self.dialect))
  let outcome : Result[R, Error] = Ok(f(sess)) catch { e => Err(e) }
  self.pool.release(conn)
  match outcome {
    Ok(value) => value
    Err(e) => raise @exec.FieldError(e.to_string())
  }
}

///|
/// Run `f` with a checked-out `@moondb.AsyncDriver` connection.
pub async fn[D : @moondb.AsyncDriver, R] AsyncDatabase::with_connection(
  self : AsyncDatabase[D],
  f : async (D) -> R,
) -> R raise @exec.FieldError {
  let conn = self.pool.acquire() catch {
    e => raise @exec.FieldError(e.to_string())
  }
  let outcome : Result[R, Error] = Ok(f(conn)) catch { e => Err(e) }
  self.pool.release(conn)
  match outcome {
    Ok(value) => value
    Err(e) => raise @exec.FieldError(e.to_string())
  }
}

///|
/// Run `sql` on a checked-out connection and return its rows.
pub async fn[D : @moondb.AsyncDriver] AsyncDatabase::rows(
  self : AsyncDatabase[D],
  sql : String,
  params~ : Array[@moondb.Value] = [],
) -> Array[@moondb.Row] raise @exec.FieldError {
  self.session(sess => {
    self.issued = self.issued + 1
    sess.query(sql, params)
  })
}

///|
/// Run `sql` on a checked-out connection and return its execution result.
pub async fn[D : @moondb.AsyncDriver] AsyncDatabase::execute(
  self : AsyncDatabase[D],
  sql : String,
  params~ : Array[@moondb.Value] = [],
) -> @moondb.ExecResult raise @exec.FieldError {
  self.session(sess => {
    self.issued = self.issued + 1
    sess.execute(sql, params)
  })
}

///|
/// Async projected `SELECT` returning rows as JSON objects.
pub async fn[D : @moondb.AsyncDriver] AsyncDatabase::select(
  self : AsyncDatabase[D],
  info : @exec.ResolveInfo,
  table : String,
  columns : Array[String],
  predicate~ : String = "",
  params~ : Array[@moondb.Value] = [],
  order_by~ : String = "",
  limit? : Int32,
  keep~ : Array[String] = [],
) -> Array[Json] raise @exec.FieldError {
  let cols = projected(info, columns, keep)
  let sql = select_sql(table, cols, predicate~, order_by~, limit?)
  let rows = self.rows(sql, params~)
  let out : Array[Json] = []
  for row in rows {
    out.push(row_json(row))
  }
  out
}

///|
/// Async projected `SELECT ... LIMIT 1` returning `None` when unmatched.
pub async fn[D : @moondb.AsyncDriver] AsyncDatabase::select_one(
  self : AsyncDatabase[D],
  info : @exec.ResolveInfo,
  table : String,
  columns : Array[String],
  predicate~ : String,
  params~ : Array[@moondb.Value] = [],
  keep~ : Array[String] = [],
) -> Json? raise @exec.FieldError {
  let rows = self.select(
    info,
    table,
    columns,
    predicate~,
    params~,
    limit=1,
    keep~,
  )
  rows.get(0)
}
