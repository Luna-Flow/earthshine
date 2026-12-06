///|
test "changes starts unfolded and the background tasks card starts folded" {
  let state = @conversation_overview.State::initial()
  assert_true(state.is_open(Changes))
  assert_false(state.is_open(BackgroundTasks))
}

///|
test "a card's title folds and unfolds only that card" {
  let state = @conversation_overview.State::initial()
  let folded = @conversation_overview.update(Toggled(Changes), state)
  assert_false(folded.is_open(Changes))
  assert_false(folded.is_open(BackgroundTasks))
  assert_true(@conversation_overview.update(Toggled(Changes), folded) == state)
  let tasks = @conversation_overview.update(Toggled(BackgroundTasks), folded)
  assert_true(tasks.is_open(BackgroundTasks))
  assert_false(tasks.is_open(Changes))
}

///|
test "the scheduled turns card takes hours and a daily count within a plan's range" {
  assert_eq(@conversation_overview.parse_every_hours("4"), Some(240))
  assert_eq(@conversation_overview.parse_every_hours(" 1.5 "), Some(90))
  assert_eq(@conversation_overview.parse_every_hours("0.5"), Some(30))
  // Closer than half an hour, longer than a week, or no number: refused.
  assert_eq(@conversation_overview.parse_every_hours("0.25"), None)
  assert_eq(@conversation_overview.parse_every_hours("169"), None)
  assert_eq(@conversation_overview.parse_every_hours("soon"), None)
  assert_eq(@conversation_overview.parse_daily_cap("4"), Some(4))
  assert_eq(@conversation_overview.parse_daily_cap("0"), None)
  assert_eq(@conversation_overview.parse_daily_cap("49"), None)
}

///|
test "the scheduled turns card starts unfolded" {
  assert_true(@conversation_overview.State::initial().is_open(ScheduledTurns))
}

///|
test "the scheduled status keeps the session's interval to the plan's" {
  let now = 100_000_000_000.0
  let hour = 3_600_000.0
  let plan : @protocol.ScheduledTurnPlan = { every_minutes: 240, daily_cap: 4, }
  let status = @conversation_overview.scheduled_status(
    Some({
      answer: "every",
      every_ms: Some(3.0 * hour),
      running: false,
      starts: [now - 30.0 * hour, now - hour],
    }),
    plan,
    now,
  )
  assert_eq(status.answer, Every(180L))
  assert_eq(status.last_day, 1)
  assert_eq(status.last_ms, Some(now - hour))
  // Four hours after the last start: the plan is wider than the session's.
  assert_eq(status.next, Some(At(now + 3.0 * hour)))
}

///|
test "the scheduled status waits out a full daily cap" {
  let now = 100_000_000_000.0
  let hour = 3_600_000.0
  let status = @conversation_overview.scheduled_status(
    Some({
      answer: "every",
      every_ms: Some(hour),
      running: false,
      starts: [now - 20.0 * hour, now - 10.0 * hour],
    }),
    { every_minutes: 60, daily_cap: 2, },
    now,
  )
  assert_eq(status.last_day, 2)
  // The oldest start in the window leaves it at now + 4 h.
  assert_eq(status.next, Some(At(now + 4.0 * hour)))
}

///|
test "the scheduled status is due once nothing holds a turn back" {
  let now = 100_000_000_000.0
  let plan : @protocol.ScheduledTurnPlan = { every_minutes: 60, daily_cap: 4, }
  let due = @conversation_overview.scheduled_status(
    Some({
      answer: "every",
      every_ms: Some(3_600_000.0),
      running: false,
      starts: [],
    }),
    plan,
    now,
  )
  assert_eq(due.next, Some(Due))
  assert_eq(due.last_ms, None)
  let running = @conversation_overview.scheduled_status(
    Some({
      answer: "every",
      every_ms: Some(3_600_000.0),
      running: true,
      starts: [now],
    }),
    plan,
    now,
  )
  assert_true(running.running)
  assert_eq(running.next, None)
  let declined = @conversation_overview.scheduled_status(
    Some({ answer: "declined", every_ms: None, running: false, starts: [], }),
    plan,
    now,
  )
  assert_eq(declined.answer, Declined)
  assert_eq(declined.next, None)
  let unread = @conversation_overview.scheduled_status(None, plan, now)
  assert_eq(unread.answer, Unknown)
  let unknown = @conversation_overview.scheduled_status(
    Some({ answer: "later", every_ms: None, running: false, starts: [], }),
    plan,
    now,
  )
  assert_eq(unknown.answer, Unknown)
}
