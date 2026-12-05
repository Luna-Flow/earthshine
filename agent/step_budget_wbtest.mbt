///|
test "a wrap-up lowers the limit to a few steps from the current one, once" {
  let budget = StepBudget()
  budget.enter(5, 100)
  assert_eq(budget.wrap_up(grace=3), 3)
  assert_eq(budget.limit(100), 8)
  guard budget.take_notice(5, 100) is Some(asked) else {
    fail("expected the wrap-up notice")
  }
  assert_true(asked.contains("asks you to finish now"))
  assert_true(asked.contains("3 steps left, counting this one"))
  // Told once; then the schedule for the lowered limit.
  assert_eq(budget.take_notice(6, 100), None)
  assert_true(
    budget.take_notice(7, 100) is Some(last) && last.contains("last step"),
  )
  // A second request never extends it.
  budget.enter(7, 100)
  assert_eq(budget.wrap_up(grace=3), 1)
  assert_eq(budget.limit(100), 8)
}

///|
test "a wrap-up near the limit keeps the limit" {
  let budget = StepBudget()
  budget.enter(98, 100)
  assert_eq(budget.wrap_up(grace=3), 2)
  assert_eq(budget.limit(100), 100)
  assert_true(
    budget.take_notice(98, 100) is Some(text) &&
    text.contains("2 steps left, counting this one"),
  )
}

///|
test "a budget nobody lowered keeps the turn's limit" {
  let budget = StepBudget()
  assert_eq(budget.limit(40), 40)
  budget.enter(0, 40)
  assert_true(
    budget.take_notice(0, 40) is Some(text) && text.contains("40 steps"),
  )
}
