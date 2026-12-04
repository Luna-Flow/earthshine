///|
test "sleep causes attribute to the environment unless a person acted" {
  let e : @vocab.SleepCause = Contention
  assert_true(e.attribution() is Environment)
  assert_true(e.wakes_by_itself())
  let p : @vocab.SleepCause = PersonPut(by={ value: "p", }, reason=None)
  assert_true(p.attribution() is Person)
  assert_true(!p.wakes_by_itself())
  assert_true(!@vocab.SleepCause::StepBudget(used=3).wakes_by_itself())
}

///|
test "priority order" {
  let hi : @vocab.Priority = { rank: 1, }
  assert_true(hi.before(@vocab.Priority::default()))
  let t0 : @vocab.Instant = { ms: 10L, }
  assert_eq(t0.until(t0.after({ ms: 5L, })).ms, 5L)
}
