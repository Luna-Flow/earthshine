///|
/// Whether `--scheduled-turns` was passed: the person gives this durable
/// session scheduled turns, turns that start with no new message as the
/// session's own time. Off unless passed.
pub fn scheduled_turns_enabled(matches : @argparse.Matches) -> Bool {
  matches is { flags: { "scheduled-turns": true, .. }, .. }
}

///|
/// The `--scheduled-turns` flag of `serve`. No env binding: the host that
/// starts the engine passes the person's choice for this process only.
fn scheduled_turns_flag() -> @argparse.FlagArg {
  FlagArg(
    "scheduled-turns",
    long="scheduled-turns",
    about="Give this durable session scheduled turns: turns started with no new message, as the session's own time, on the schedule the session sets. Without it they are taken back.",
  )
}

///|
/// For tests only: `EARTHSHINE_SCHEDULED_TURN_CLOCK_MS`, a positive number of
/// milliseconds, runs scheduled turns on a short clock. The engine checks
/// this often whether one is due, and the spans of the limits (the quiet an
/// offer turn waits for, the shortest and the default spacing) shrink to it.
/// `None` when unset or not a positive number, as in every real use.
pub fn scheduled_turn_test_clock_ms() -> Int32? {
  guard @env.get_env_var("EARTHSHINE_SCHEDULED_TURN_CLOCK_MS") is Some(text) else {
    return None
  }
  Some(@cli.parse_positive_int(text, "EARTHSHINE_SCHEDULED_TURN_CLOCK_MS")) catch {
    _ => None
  }
}
