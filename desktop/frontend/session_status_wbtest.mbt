///|
/// The engine reports the session asleep after a turn the environment ended;
/// the row shows it asleep rather than failed, and awake again once the next
/// turn wakes it.
test "a session the environment interrupted shows asleep, not failed" {
  let dispatch = test_dispatch()
  let (_, failed) = update_dev(
    dispatch,
    Finished(run_id="r7", status="failed", answer=None),
    running_model(),
  )
  let (_, asleep) = update_dev(
    dispatch,
    Engine(
      None,
      @wire.SessionLife(
        state="asleep",
        since_ms=Some(1000.0),
        cause=Some("rate limited (429) after retries"),
      ),
      session="desktop-test",
    ),
    failed,
  )
  assert_true(
    asleep.active().controls.life()
    is Some(Asleep(cause=Some("rate limited (429) after retries"), ..)),
  )
  assert_true(
    session_component_input(asleep, Local, "desktop-test", "Task A").run_mark
    is @conversation.AsleepMark,
  )
  let (_, awake) = update_dev(
    dispatch,
    Engine(
      None,
      @wire.SessionLife(state="awake", since_ms=None, cause=None),
      session="desktop-test",
    ),
    asleep,
  )
  assert_false(
    session_component_input(awake, Local, "desktop-test", "Task A").run_mark
    is @conversation.AsleepMark,
  )
}
