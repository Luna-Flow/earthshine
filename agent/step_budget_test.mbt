///|
test "step notices: the limit first, then what remains near the end" {
  let notices = [ for step in 0..<12 => @agent.step_notice(step, 12) ]
  assert_true(notices[0] is Some(text) && text.contains("you have 12 steps"))
  // 10 left at step 2, 3 left at step 9, the last step at 11.
  assert_true(notices[2] is Some(text) && text.contains("10 of your 12 steps"))
  assert_true(notices[9] is Some(text) && text.contains("3 of your 12 steps"))
  assert_true(notices[11] is Some(text) && text.contains("last step"))
  let quiet = [1, 3, 4, 5, 6, 7, 8, 10]
  for step in quiet {
    assert_true(notices[step] is None, msg="step \{step}")
  }
}

///|
test "step notices: half of a long limit, none past it or when unbounded" {
  assert_true(
    @agent.step_notice(150, 300) is Some(text) &&
    text.contains("150 of your 300 steps remain"),
  )
  // A short limit is not halved: 10 and 3 already cover it.
  assert_eq(
    @agent.step_notice(10, 20),
    Some("10 of your 20 steps remain. Submit your report before they run out."),
  )
  assert_true(@agent.step_notice(15, 30) is None)
  assert_true(@agent.step_notice(300, 300) is None)
  assert_true(@agent.step_notice(0, @agent.unbounded_max_steps) is None)
  // A one-step turn is told only that it is its last.
  assert_true(
    @agent.step_notice(0, 1) is Some(text) && text.contains("last step"),
  )
}
