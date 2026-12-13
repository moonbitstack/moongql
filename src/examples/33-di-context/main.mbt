///|
fn main {
  let ide_key : @moondi.Key[String] = @moondi.key("gql.ide")
  let mod_ = @moondi.di_module().provide(
    ide_key,
    _ => {
      ignore(@moongql.graphiql)
      "graphiql"
    },
    lifetime=Singleton,
  )
  let container = @moondi.Container::of([mod_])
  container.run(scope => {
    let ide = scope[ide_key]
    println("moongql 33-di-context: ide=\{ide}")
  })
}
