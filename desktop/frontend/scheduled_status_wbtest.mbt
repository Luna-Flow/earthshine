///|
test "the minute tick reads the list again only for a shown conversation with scheduled turns" {
  let dispatch = test_dispatch()
  let (_, shown) = update(dispatch, ToggleOverview, begun_model())
  guard shown.active_conversation() is Some(conv) else {
    fail("the fixture has a conversation on screen")
  }
  let generation = (model : Model) => {
    model.device_state(conv.device).map(dev => dev.sessions_request_generation)
  }
  // Turned off for the conversation: the tick reads nothing.
  let (_, idle) = update(dispatch, ScheduledStatusTick, shown)
  assert_eq(generation(idle), generation(shown))
  let given = shown.with_host_settings(mirror => {
    ..mirror,
    current: mirror.current.map((current : HostSettings) => {
      ..current,
      scheduled_turns: true,
      scheduled_turn_sessions: Map([
        (conv.session_id.to_string(), @protocol.default_scheduled_turn_plan),
      ]),
    }),
  })
  let (_, read) = update(dispatch, ScheduledStatusTick, given)
  assert_true(generation(read) != generation(given))
  // With the overview hidden the tick reads nothing.
  let (_, hidden) = update(dispatch, ToggleOverview, given)
  let (_, quiet) = update(dispatch, ScheduledStatusTick, hidden)
  assert_eq(generation(quiet), generation(hidden))
}
