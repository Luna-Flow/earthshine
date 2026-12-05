///|
test "the heartbeat reports only the detail it actually has" {
  let clock_ms = 1_000_000.0
  let full : @transcript.RunHeartbeat = {
    stage: Thinking,
    step: None,
    started_ms: Some(clock_ms - 134_000.0),
    tokens: 12_345,
  }
  assert_eq(
    run_status_label(English, full, clock_ms),
    "Thinking… (2m 14s · 12.3k tokens)",
  )
  assert_eq(
    run_status_label(SimplifiedChinese, full, clock_ms),
    "正在思考… (2m 14s · 12.3k 个词元)",
  )
  assert_eq(
    run_status_label(English, { ..full, started_ms: None, }, clock_ms),
    "Thinking… (12.3k tokens)",
  )
  assert_eq(
    run_status_label(English, { ..full, tokens: 0, }, clock_ms),
    "Thinking… (2m 14s)",
  )
  assert_eq(
    run_status_label(
      English,
      { ..full, started_ms: None, tokens: 0, },
      clock_ms,
    ),
    "Thinking…",
  )
  assert_eq(
    run_status_label(English, { ..full, started_ms: Some(clock_ms), }, clock_ms),
    "Thinking… (12.3k tokens)",
  )
  assert_eq(run_stage_label(English, Starting), "Starting…")
  assert_eq(
    run_status_label(
      English,
      { stage: Working, step: Some(3), started_ms: None, tokens: 0, },
      clock_ms,
    ),
    "Working · step 3",
  )
  assert_eq(
    run_stage_label(
      English,
      Retrying(attempt=2, max_attempts=5, reason="Stream ended before [DONE]"),
    ),
    "Retrying · attempt 2/5 · Stream ended before [DONE]",
  )
  assert_eq(run_stage_label(English, Working), "Working…")
  assert_eq(run_stage_label(English, Stopping), "Stopping…")
  for stage in [@transcript.RunStage::Working, Thinking] {
    assert_eq(
      run_status_parts(
        English,
        { ..full, stage, step: Some(3), },
        clock_ms,
        working_caption="Read api.mbt",
      ),
      ("Read api.mbt", Some("(step 3 · 2m 14s · 12.3k tokens)")),
    )
  }
  assert_eq(
    run_status_parts(
      English,
      { ..full, stage: AwaitingApproval, },
      clock_ms,
      working_caption="Read api.mbt",
    ),
    ("Waiting for your approval…", Some("(2m 14s · 12.3k tokens)")),
  )
}

///|
fn run_details_input(
  run : @transcript.RunHeartbeat,
  show_run_details~ : Bool,
) -> Input {
  Input(
    source=OpenSeek,
    active_session="desktop-test",
    current_project=None,
    projects=[],
    can_choose_project=false,
    project_menu_open=false,
    project_query="",
    root=None,
    items=[],
    run~,
    show_run_details~,
    streaming_response=None,
    streaming_identity="",
  )
}

///|
/// "Show run details" off (the default) leaves the live status with its stage
/// only, and the 1s clock that would refresh the elapsed time is not mounted.
test "run details and their clock follow the setting" {
  let clock_ms = 1_000_000.0
  let run : @transcript.RunHeartbeat = {
    stage: Working,
    step: Some(3),
    started_ms: Some(clock_ms - 134_000.0),
    tokens: 12_345,
  }
  let hidden = run_details_input(run, show_run_details=false)
  assert_false(hidden.run_clock_ticks())
  guard hidden.run is Some(hidden_run) else { fail("run dropped") }
  assert_eq(run_status_label(English, hidden_run, clock_ms), "Working…")
  let shown = run_details_input(run, show_run_details=true)
  assert_true(shown.run_clock_ticks())
  guard shown.run is Some(shown_run) else { fail("run dropped") }
  assert_eq(
    run_status_label(English, shown_run, clock_ms),
    "Working · step 3 (2m 14s · 12.3k tokens)",
  )
  // With the setting on, a run whose start this page did not witness still
  // has nothing to measure, so the clock stays unmounted.
  assert_false(
    run_details_input({ ..run, started_ms: None, }, show_run_details=true).run_clock_ticks(),
  )
}
