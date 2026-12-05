///|
#cfg(not(platform="windows"))
async test "job_stop cancels a running job" {
  @async.with_task_group(group => {
    let bg = @bgjobs.BgJobRuntime(AgentTaskScope(group))
    let id = bg.start(program="sleep", args=["30"], command="sleep 30")
    @async.sleep(50)
    assert_true(bg.snapshot(id).unwrap().status is Running)
    let action = match @job_stop.definition(bg).execute {
      Async(execute) => execute({ "job_id": id })
      Sync(_) => fail("job_stop should be async")
    }
    guard action is Respond(output) else { fail("expected a Respond action") }
    assert_false(output.is_error)
    assert_true(output.content.contains("stopped"))
    assert_true(bg.snapshot(id).unwrap().status is Stopped)
  })
}

///|
#cfg(not(platform="windows"))
async test "job_stop reports a job that already finished instead of stopping it" {
  @async.with_task_group(group => {
    let bg = @bgjobs.BgJobRuntime(AgentTaskScope(group))
    let id = bg.start(program="sh", args=["-c", "exit 3"], command="exit 3")
    for _ in 0..<200 {
      if bg.snapshot(id).unwrap().status is Exited(_) {
        break
      }
      @async.sleep(20)
    }
    assert_true(bg.snapshot(id).unwrap().status is Exited(3))
    let action = match @job_stop.definition(bg).execute {
      Async(execute) => execute({ "job_id": id })
      Sync(_) => fail("job_stop should be async")
    }
    guard action is Respond(output) else { fail("expected a Respond action") }
    assert_false(output.is_error)
    assert_eq(
      output.content,
      "background job \{id} already finished (exit=3); nothing to stop",
    )
    // A second stop of a stopped job says so too.
    let sleeper = bg.start(program="sleep", args=["30"], command="sleep 30")
    @async.sleep(50)
    assert_true(bg.stop(sleeper))
    let again = match @job_stop.definition(bg).execute {
      Async(execute) => execute({ "job_id": sleeper })
      Sync(_) => fail("job_stop should be async")
    }
    guard again is Respond(again) else { fail("expected a Respond action") }
    assert_true(again.content.contains("had already stopped"))
  })
}

///|
#cfg(not(platform="windows"))
async test "job_stop errors on an unknown job id" {
  @async.with_task_group(group => {
    let bg = @bgjobs.BgJobRuntime(AgentTaskScope(group))
    let action = match @job_stop.definition(bg).execute {
      Async(execute) => execute({ "job_id": "nope" })
      Sync(_) => fail("job_stop should be async")
    }
    guard action is Respond(output) else { fail("expected a Respond action") }
    assert_true(output.is_error)
    assert_true(output.content.contains("no background job"))
  })
}

///|
/// Mark the platform-gated test imports as used: this binding is `_`-prefixed
/// (never warned about) and its body is never evaluated.
let _unused_test_imports : Unit = {
  ignore(@agent_runtime.default_agent_event_capacity)
  ignore(@async.sleep)
}
