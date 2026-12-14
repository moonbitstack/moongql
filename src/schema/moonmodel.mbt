// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn gql_type_of_model_type(kind : @moonmodel.Type) -> GqlType {
  match kind {
    Bool => Scalar("Boolean")
    Int | Big => Scalar("Int")
    Real => Scalar("Float")
    Text | Bytes | Stamp | Dict(_) | Nest(_) | Any | Raw(_) | Wire(_) =>
      Scalar("String")
    List(inner) => ListOf(gql_type_of_model_type(inner))
    Ref(target) => Named(target)
  }
}

///|
fn gql_type_of_model_field(f : @moonmodel.Field) -> GqlType {
  let base = gql_type_of_model_type(f.kind)
  if !f.nullable && f.required {
    NonNull(base)
  } else {
    base
  }
}

///|
/// Project a `@moonmodel.Model` into a GraphQL `ObjectType` on `self`.
pub fn Schema::add_model(
  self : Schema,
  model : @moonmodel.Model,
  type_name? : String,
) -> ObjectType {
  let name = match type_name {
    Some(n) => n
    None => model.name
  }
  let obj = self.object(name)
  for f in model.fields {
    obj.field(f.name, gql_type_of_model_field(f))
  }
  obj
}
