///|
test "the engine's session_life event sets the session's life" {
  let state = @engine_session.State::empty()
  assert_true(state.life() is None)
  let asleep = state.event(
    @wire.SessionLife(
      state="asleep",
      since_ms=Some(5.0),
      cause=Some("rate limited (429) after retries"),
    ),
  )
  assert_true(
    asleep.life()
    is Some(
      Asleep(since_ms=Some(5.0), cause=Some("rate limited (429) after retries")),
    ),
  )
  assert_true(
    @engine_session.is_idle_event(
      @wire.SessionLife(state="awake", since_ms=None, cause=None),
    ),
  )
  let left = asleep.event(
    @wire.SessionLife(state="left_closed", since_ms=None, cause=None),
  )
  assert_true(left.life() is Some(LeftClosed))
  // A state this client does not know keeps the last one it knew.
  let unknown = left.event(
    @wire.SessionLife(state="dreaming", since_ms=None, cause=None),
  )
  assert_true(unknown.life() is Some(LeftClosed))
  assert_true(
    unknown
    .event(@wire.SessionLife(state="awake", since_ms=None, cause=None))
    .life()
    is Some(Awake),
  )
}
