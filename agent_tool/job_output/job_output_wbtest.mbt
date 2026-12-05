///|
/// A worker's output says where its change is and the plain git that
/// reviews and takes it: the engine handed it over when the worker ended.
test "a worker's output says where its change is and how to take it" {
  let info : @protocol.SubagentInfo = {
    kind: "worker",
    label: "add b",
    session: "parent-sr-1",
    queued: None,
    launch: Direct,
    max_steps: None,
    outcome: Some(Captured),
    usage: None,
    report: None,
    partial: None,
    workspace: Worktree({
      name: "add-b",
      path: "/repo/.worktrees/add-b",
      branch: "earthshine/add-b--1a2b3c4d-sr-1",
      base: "ba5e",
      allowed_paths: ["lib"],
      state: Committed(commit="c0ffee"),
    }),
  }
  guard subagent_output("job-1", info, false, None) is Respond(output) else {
    fail("expected a response")
  }
  // Where the change is, and the plain git that takes it.
  assert_true(
    output.content.contains("commit c0ffee on branch earthshine/add-b"),
    msg=output.content,
  )
  assert_true(output.content.contains("git cherry-pick c0ffee"))
  assert_true(output.content.contains("git diff ba5e c0ffee"))
}

///|
/// A child that ended without a report still shows what it found, under its
/// not-reported outcome.
test "an unreported subagent's output shows its partial account" {
  let info : @protocol.SubagentInfo = {
    kind: "explore",
    label: "callers",
    session: "parent-sr-2",
    queued: None,
    launch: Direct,
    max_steps: None,
    outcome: Some(MaxSteps),
    usage: None,
    report: None,
    partial: Some({
      saved: Some("f is called from a.mbt:3"),
      last_message: Some("checking b.mbt next"),
      truncated: false,
    }),
    workspace: InPlace,
  }
  guard subagent_output("job-2", info, false, None) is Respond(output) else {
    fail("expected a response")
  }
  let content = output.content
  assert_true(content.contains("ended: ran out of steps"), msg=content)
  assert_true(
    content.contains(
      "partial report it saved (not validated):\nf is called from a.mbt:3",
    ),
    msg=content,
  )
  assert_true(content.contains("its last message:\nchecking b.mbt next"))
}

///|
/// A running subagent says how far into its step limit it is, so the caller
/// can judge whether its task fits.
test "a running subagent's output shows its steps against its limit" {
  let info : @protocol.SubagentInfo = {
    kind: "explore",
    label: "callers",
    session: "parent-sr-3",
    queued: None,
    launch: Direct,
    max_steps: Some(300),
    outcome: None,
    usage: None,
    report: None,
    partial: None,
    workspace: InPlace,
  }
  guard subagent_output("job-3", info, true, None, steps_taken=42)
    is Respond(output) else {
    fail("expected a response")
  }
  assert_true(output.content.contains("running: wait with job_wait"))
  assert_true(
    output.content.contains("steps: 42 of its limit of 300"),
    msg=output.content,
  )
  guard subagent_output("job-3", info, true, None) is Respond(unread) else {
    fail("expected a response")
  }
  assert_true(unread.content.contains("step limit: 300"), msg=unread.content)
}

///|
/// A subagent waiting for room on its model endpoint reads as queued, with
/// why, not as running.
test "a queued subagent's output says it is queued and why" {
  let info : @protocol.SubagentInfo = {
    kind: "explore",
    label: "callers",
    session: "parent-sr-3",
    queued: Some({ reason: "4 sessions fill the endpoint's room", ahead: 1, }),
    launch: Direct,
    max_steps: Some(40),
    outcome: None,
    usage: None,
    report: None,
    partial: None,
    workspace: InPlace,
  }
  guard subagent_output("job-3", info, true, None) is Respond(output) else {
    fail("expected a response")
  }
  let content = output.content
  assert_true(
    content.contains("queued (4 sessions fill the endpoint's room;"),
    msg=content,
  )
  assert_false(content.contains("running:"), msg=content)
}
