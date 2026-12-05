///|
/// A worker's output says where its change is and the plain git that
/// reviews and takes it: the engine handed it over when the worker ended.
test "a worker's output says where its change is and how to take it" {
  let info : @protocol.SubagentInfo = {
    kind: "worker",
    label: "add b",
    session: "parent-sr-1",
    launch: Direct,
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
    launch: Direct,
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
