///|
test "a listed session carries its scheduled turns from its event log" {
  let hour = 3_600_000.0
  assert_eq(listed_scheduled_turns(@luna_tool.StatusView::new()), None)
  let offered = @luna_tool.StatusView::new().apply(
    ScheduledTurnsOffered(at=1.0),
  )
  assert_eq(
    listed_scheduled_turns(offered),
    Some({ answer: "offered", every_ms: None, running: false, starts: [], }),
  )
  let asking = offered.apply(ScheduledTurnStarted(at=2.0, offer=true))
  assert_eq(
    listed_scheduled_turns(asking),
    Some({
      answer: "offer_running",
      every_ms: None,
      running: true,
      starts: [2.0],
    }),
  )
  let answered = asking
    .apply(ScheduleSet(at=3.0, every_ms=Some(6.0 * hour)))
    .apply(ScheduledTurnEnded(at=4.0, interrupted=false))
  assert_eq(
    listed_scheduled_turns(answered),
    Some({
      answer: "every",
      every_ms: Some(6.0 * hour),
      running: false,
      starts: [2.0],
    }),
  )
  // Taken back, the turns that ran still show.
  let withdrawn = answered.apply(ScheduledTurnsWithdrawn(at=5.0))
  assert_eq(
    listed_scheduled_turns(withdrawn).map(state => state.answer),
    Some("off"),
  )
}

///|
test "a listed session carries at most its latest scheduled turn starts" {
  let mut view = @luna_tool.StatusView::new()
    .apply(ScheduledTurnsOffered(at=0.0))
    .apply(ScheduledTurnStarted(at=1.0, offer=true))
    .apply(ScheduleSet(at=1.0, every_ms=Some(1.0)))
    .apply(ScheduledTurnEnded(at=1.0, interrupted=false))
  for i in 2..<1500 {
    view = view
      .apply(ScheduledTurnStarted(at=i.to_double() * 10.0, offer=false))
      .apply(
        ScheduledTurnEnded(at=i.to_double() * 10.0 + 1.0, interrupted=false),
      )
  }
  guard listed_scheduled_turns(view) is Some(state) else {
    fail("the session was given scheduled turns")
  }
  assert_eq(state.starts.length(), @protocol.max_scheduled_turn_starts)
  assert_eq(state.starts.last(), Some(14990.0))
}
