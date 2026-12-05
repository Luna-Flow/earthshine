///|
fn all_errors() -> Array[@data.DataError] {
  [
    UnknownAttribute(attr="a"),
    WrongType(attr="a", expected=Int, got=Str),
    Retyped(
      attr="a",
      was_type=Int,
      was_cardinality=One,
      new_type=Str,
      new_cardinality=Many,
    ),
    NotCurrent(entity=eid(1), attr="a", value=Int(1L)),
    TimeWentBack(at=1L, previous=2L),
    DuplicateTx(tx=tid(1)),
    UnknownTx(tx=tid(1)),
    ChainBroken(at=3, tx=tid(1)),
    Unsafe(rule=0, variable="x"),
    UnknownRelation(relation="r"),
    ArityMismatch(relation="r", expected=2, got=1),
    TypeConflict(variable="x", first=Str, second=Ref),
    BadIdentifier(name="Bad"),
    DecodeFailed(binding={ "x": Int(1L) }),
    Unsupported(what="thing"),
  ]
}

///|
test "every error variant has a constraint and a next step" {
  let errors = all_errors()
  assert_eq(errors.length(), 15)
  for e in errors {
    assert_true(e.constraint().length() > 10)
    assert_true(e.next_step().length() > 10)
    assert_true(!e.constraint().contains("\u{2014}"))
    assert_true(!e.next_step().contains("\u{2014}"))
    assert_true(!e.constraint().contains("must"))
    assert_true(!e.next_step().contains("must"))
  }
}

///|
test "constraints and next steps carry the facts" {
  assert_eq(
    @data.DataError::WrongType(attr="age", expected=Int, got=Str).constraint(),
    "attribute age holds Int values, not Str",
  )
  assert_eq(
    @data.DataError::Unsafe(rule=2, variable="z").constraint(),
    "every variable in a rule head or a NotEqual is bound by a Fact or Rel literal of the body, and z in rule 2 is not",
  )
  assert_eq(
    @data.DataError::Unsafe(rule=2, variable="z").next_step(),
    "add a body literal that binds z, or remove it from the head",
  )
  assert_eq(
    @data.DataError::TimeWentBack(at=1L, previous=5L).next_step(),
    "give this transaction a time of at least 5",
  )
  assert_eq(
    @data.DataError::BadIdentifier(name="Bad").constraint(),
    "names that become SQL identifiers match [a-z][a-z0-9_]*, and \"Bad\" does not",
  )
  assert_eq(
    @data.DataError::DecodeFailed(binding={ "x": Int(1L) }).constraint(),
    "a query result decodes into the requested type, and the binding {x=1} does not",
  )
}
