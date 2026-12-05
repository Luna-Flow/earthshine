///|
test "the engine's session_status event sets the session's status" {
  let state = @engine_session.State::empty()
  assert_true(state.status() is None)
  let suspended = state.event(
    @wire.SessionStatus(
      status="suspended",
      resumable=None,
      since_ms=Some(5.0),
      reason=Some("rate limited (429) after retries"),
    ),
  )
  assert_true(
    suspended.status()
    is Some(
      Suspended(
        since_ms=Some(5.0),
        reason=Some("rate limited (429) after retries"),
      ),
    ),
  )
  assert_true(
    @engine_session.is_idle_event(
      @wire.SessionStatus(
        status="active",
        resumable=None,
        since_ms=None,
        reason=None,
      ),
    ),
  )
  let left = suspended.event(
    @wire.SessionStatus(
      status="left",
      resumable=Some(false),
      since_ms=None,
      reason=None,
    ),
  )
  assert_true(left.status() is Some(Left(resumable=false)))
  // A status this client does not know keeps the last one it knew.
  let unknown = left.event(
    @wire.SessionStatus(
      status="dreaming",
      resumable=None,
      since_ms=None,
      reason=None,
    ),
  )
  assert_true(unknown.status() is Some(Left(resumable=false)))
  assert_true(
    unknown
    .event(
      @wire.SessionStatus(
        status="active",
        resumable=None,
        since_ms=None,
        reason=None,
      ),
    )
    .status()
    is Some(Active),
  )
}
