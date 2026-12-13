///|
test "moongql ResolveInfo resolves @moondi.Key[T] with moontest TestCtx" {
  let k_repo : @moondi.Key[String] = @moondi.key("gql-repo")
  let m = @moondi.di_module().provide(k_repo, _s => "memory://books")
  let c = @moondi.Container::of([m])
  let ctx = @moontest.TestCtx::new(name="moongql-di", container=c)
  let info : @moongql.ResolveInfo = {
    parent: Json::null(),
    args: Map([]),
    ctx: Json::null(),
    field_name: "books",
    selection: [],
    di_scope: ctx.di_scope(),
  }
  let repo = info.resolve(k_repo)
  @moontest.expect(repo).to_eq("memory://books")
  ctx.close()
}
