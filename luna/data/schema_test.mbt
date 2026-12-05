///|
test "declare, same spec again, and spec lookup" {
  let s = people_schema()
  s.declare_(name_attr)
  assert_eq(
    s.spec("name"),
    Some({ name: "name", value_type: Str, cardinality: One, deprecated: false, }),
  )
  assert_eq(s.spec("nope"), None)
  assert_eq(s.specs().map(fn(x) { x.name }), [
    "name", "age", "tags", "active", "friend", "born",
  ])
}

///|
test "retyping an attribute is refused" {
  let s = people_schema()
  let wrong_type : @data.Attr[Int64] = @data.Attr::new("name", One)
  let wrong_card : @data.Attr[String] = @data.Attr::new("name", Many)
  assert_true(
    refused(fn() raise @data.DataError { s.declare_(wrong_type) })
    is Some(
      Retyped(
        attr="name",
        was_type=Str,
        was_cardinality=One,
        new_type=Int,
        new_cardinality=One,
      ),
    ),
  )
  assert_true(
    refused(fn() raise @data.DataError { s.declare_(wrong_card) })
    is Some(
      Retyped(
        attr="name",
        was_type=Str,
        was_cardinality=One,
        new_type=Str,
        new_cardinality=Many,
      ),
    ),
  )
}

///|
test "declaring a name that cannot be an identifier is refused" {
  let s = @data.Schema::new()
  for bad in ["", "Name", "1a", "a-b", "a b", "a\"; DROP TABLE log; --", "é"] {
    let a : @data.Attr[String] = @data.Attr::new(bad, One)
    assert_true(
      refused(fn() raise @data.DataError { s.declare_(a) })
      is Some(BadIdentifier(name=_)),
    )
  }
  assert_eq(s.specs().length(), 0)
  assert_true(@data.is_identifier("a_b2"))
  assert_true(!@data.is_identifier("_a"))
}

///|
test "deprecation keeps the attribute and is idempotent" {
  let s = people_schema()
  s.deprecate("age")
  s.deprecate("age")
  assert_eq(s.spec("age").map(fn(x) { x.deprecated }), Some(true))
  assert_eq(s.spec("name").map(fn(x) { x.deprecated }), Some(false))
  s.declare_(age_attr)
  assert_eq(s.spec("age").map(fn(x) { x.deprecated }), Some(true))
  assert_true(
    refused(fn() raise @data.DataError { s.deprecate("ghost") })
    is Some(UnknownAttribute(attr="ghost")),
  )
}
