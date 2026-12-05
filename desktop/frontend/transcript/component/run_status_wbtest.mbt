///|
test "the run status says what the run is doing, with no figures" {
  let thinking : @transcript.RunHeartbeat = { stage: Thinking, }
  assert_eq(run_status_text(English, thinking), "Thinking…")
  assert_eq(run_status_text(SimplifiedChinese, thinking), "正在思考…")
  assert_eq(run_stage_label(English, Starting), "Starting…")
  assert_eq(run_status_text(English, { stage: Working, }), "Working…")
  assert_eq(
    run_stage_label(
      English,
      Retrying(attempt=2, max_attempts=5, reason="Stream ended before [DONE]"),
    ),
    "Retrying · attempt 2/5 · Stream ended before [DONE]",
  )
  assert_eq(run_stage_label(English, Stopping), "Stopping…")
  // While the run works, its latest tool caption stands in for the stage.
  for stage in [@transcript.RunStage::Working, Thinking] {
    assert_eq(
      run_status_text(English, { stage, }, working_caption="Read api.mbt"),
      "Read api.mbt",
    )
  }
  // A run blocked on the person says so, whatever it last did.
  assert_eq(
    run_status_text(
      English,
      { stage: AwaitingApproval, },
      working_caption="Read api.mbt",
    ),
    "Waiting for your approval…",
  )
}
