///|
/// The engine reports the session suspended after a turn the environment
/// ended; the row shows it suspended rather than failed, and active again once
/// the next turn resumes it.
test "a session the environment interrupted shows suspended, not failed" {
  let dispatch = test_dispatch()
  let (_, failed) = update_dev(
    dispatch,
    Finished(run_id="r7", status="failed", answer=None),
    running_model(),
  )
  let (_, suspended) = update_dev(
    dispatch,
    Engine(
      None,
      @wire.SessionStatus(
        status="suspended",
        resumable=None,
        since_ms=Some(1000.0),
        reason=Some("rate limited (429) after retries"),
      ),
      session="desktop-test",
    ),
    failed,
  )
  assert_true(
    suspended.active().controls.status()
    is Some(Suspended(reason=Some("rate limited (429) after retries"), ..)),
  )
  assert_true(
    session_component_input(suspended, Local, "desktop-test", "Task A").run_mark
    is @conversation.SuspendedMark,
  )
  let (_, active) = update_dev(
    dispatch,
    Engine(
      None,
      @wire.SessionStatus(
        status="active",
        resumable=None,
        since_ms=None,
        reason=None,
      ),
      session="desktop-test",
    ),
    suspended,
  )
  assert_false(
    session_component_input(active, Local, "desktop-test", "Task A").run_mark
    is @conversation.SuspendedMark,
  )
}
