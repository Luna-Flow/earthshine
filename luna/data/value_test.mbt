///|
fn[T : @data.Codec] dec(v : @data.Value) -> T? {
  T::from_value(v)
}

///|
fn[T : @data.Codec] vt(_witness : T?) -> @data.ValueType {
  T::value_type()
}

///|
test "ulid has 26 crockford characters and exact encodings" {
  assert_eq(@data.ulid(0L, 0UL), "00000000000000000000000000")
  assert_eq(@data.ulid(1L, 0UL), "00000000010000000000000000")
  assert_eq(@data.ulid(0L, 31UL), "0000000000000000000000000Z")
  assert_eq(@data.ulid(0L, 32UL), "00000000000000000000000010")
  assert_eq(@data.ulid(0L, 0xFFFFFFFFFFFFFFFFUL), "0000000000000FZZZZZZZZZZZZ")
  assert_eq(@data.ulid(0xFFFFFFFFFFFFL, 0UL).length(), 26)
  assert_eq(@data.ulid(0xFFFFFFFFFFFFL, 0UL)[:1].to_owned(), "7")
}

///|
test "ulid sorts by time" {
  let rng = Rng::new(7UL)
  for _ in 0..<200 {
    let t1 = rng.below(1000000).to_int64()
    let t2 = t1 + 1L + rng.below(1000).to_int64()
    let e1 = rng.below(1000000).to_uint64()
    let e2 = rng.below(1000000).to_uint64()
    assert_true(@data.ulid(t1, e1) < @data.ulid(t2, e2))
  }
}

///|
test "codec round trips and refuses the wrong tag" {
  assert_eq(@data.Codec::to_value("a"), Str("a"))
  assert_eq(@data.Codec::to_value(5L), Int(5L))
  assert_eq(@data.Codec::to_value(true), Bool(true))
  assert_eq(@data.Codec::to_value(eid(1)), Ref(eid(1)))
  assert_eq(@data.Codec::to_value(@data.Timestamp::{ ms: 9L, }), Time(9L))
  assert_eq((dec(Str("a")) : String?), Some("a"))
  assert_eq((dec(Int(1L)) : String?), None)
  assert_eq((dec(Int(1L)) : Int64?), Some(1L))
  assert_eq((dec(Bool(true)) : Int64?), None)
  assert_eq((dec(Bool(false)) : Bool?), Some(false))
  assert_eq((dec(Str("x")) : Bool?), None)
  assert_eq((dec(Ref(eid(2))) : @data.EntityId?), Some(eid(2)))
  assert_eq((dec(Time(2L)) : @data.EntityId?), None)
  assert_eq((dec(Time(2L)) : @data.Timestamp?), Some({ ms: 2L, }))
  assert_eq((dec(Int(2L)) : @data.Timestamp?), None)
  assert_eq(vt((None : String?)), Str)
  assert_eq(vt((None : Int64?)), Int)
  assert_eq(vt((None : Bool?)), Bool)
  assert_eq(vt((None : @data.EntityId?)), Ref)
  assert_eq(vt((None : @data.Timestamp?)), Time)
}

///|
test "attr carries its name, cardinality and value type" {
  assert_eq(age_attr.name, "age")
  assert_eq(age_attr.cardinality, One)
  assert_eq(age_attr.value_type(), Int)
  assert_eq(friend_attr.value_type(), Ref)
  assert_eq(@data.Value::Str("x").value_type(), Str)
  assert_eq(@data.Value::Time(1L).value_type(), Time)
}

///|
test "value text is readable" {
  assert_eq(@data.Value::Str("a\"b").to_text(), "\"a\\\"b\"")
  assert_eq(@data.Value::Int(-3L).to_text(), "-3")
  assert_eq(@data.Value::Bool(true).to_text(), "true")
  assert_eq(@data.Value::Time(4L).to_text(), "time:4")
  assert_eq(@data.Value::Ref({ value: "X", }).to_text(), "ref:X")
}
