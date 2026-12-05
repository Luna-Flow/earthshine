///|
/// "Send now" on a queued message: the host writes `interrupt` while the old
/// turn is open, the engine aborts that turn and starts the message's turn in
/// the same process. The aborted run closes as aborted, and the host opens the
/// message's pre-minted run on that close, so every event of the new turn —
/// through its own finish — is tracked under the new run.
#cfg(not(platform="windows"))
async test "an interrupt closes the interrupted run and tracks the turn it starts" {
  let manager = new_engine_manager("/bin/sh")
  let emitted : Array[EngineEvent] = []
  let sink = EventSink(event => emitted.push(event))
  @async.with_task_group(group => {
    // What serve prints after reading an interrupt mid-turn.
    let process = @process.spawn(
      group,
      "/bin/sh",
      [
        "-c", "printf '%s\\n' '{\"event\":\"agent_aborted\",\"reason\":\"interrupted\"}' '{\"event\":\"agent_step\",\"step\":1}' '{\"event\":\"agent_finished\",\"answer\":\"read it\"}'",
      ],
      stdin=FeedFromParent,
      stdout=Collect,
      no_wait=true,
    )
    let engine = test_serve_engine(
      "s-send-now",
      process.stdin,
      process,
      sink,
      phase=Running(run_id="r-old", compact_queued=false),
    )
    let sessions : Map[String, SessionSlot] = Map([])
    let slot = slot_for(sessions, "s-send-now")
    slot.engine = Some(engine)
    manager.pump = Serving(sessions~)
    engine.queued_runs.push({
      id: "queue-1",
      run_id: "r-next",
      content: Content([Text("stop, read this")]),
    })
    engine.queued_runs.push({
      id: "queue-2",
      run_id: "r-later",
      content: Content([Text("afterwards")]),
    })
    let reply = queue_run(manager, {
      action: QueueInterrupt(id="queue-1"),
      run_id: "r-old",
    })
    assert_true(reply.accepted)
    // The first interrupt owns the next turn; a second one is refused.
    let second = queue_run(manager, {
      action: QueueInterrupt(id="queue-2"),
      run_id: "r-old",
    })
    assert_false(second.accepted)
    guard engine.commands.try_get() is Some(written) else {
      fail("expected the interrupt command to be queued for the engine")
    }
    assert_true(
      written.command.to_json()
      is {
        "command": "interrupt",
        "content": "stop, read this",
        "submission_id": "queue-1",
        ..
      },
    )
    assert_eq(engine.queued_runs.map(queued => queued.id), ["queue-2"])
    let stderr_task = group.spawn(no_wait=true, () => "")
    engine.run(manager, process.stdout, stderr_task)
    let lifecycle : Array[String] = []
    for event in emitted {
      match event {
        Started(started) =>
          lifecycle.push(
            "started \{started.run_id} \{started.submission_id.unwrap_or("")}",
          )
        StreamEvent({ run_id, event: AgentStep(..), .. }) =>
          lifecycle.push("step \{run_id.unwrap_or("")}")
        Finished(finished) =>
          lifecycle.push("finished \{finished.run_id} \{finished.status}")
        _ => ()
      }
    }
    // The rest of the queue survives the interrupt and is promoted on the
    // new turn's ordinary close; this fake engine then exits, which fails
    // that last run.
    assert_eq(lifecycle, [
      "finished r-old aborted", "started r-next queue-1", "step r-next", "finished r-next finished",
      "started r-later queue-2", "finished r-later failed",
    ])
    group.return_immediately()
  })
}

///|
/// With a turn open, an `interrupt` session command must target that run; it
/// is never forwarded raw, which would start a turn no run tracks.
#cfg(not(platform="windows"))
async test "an interrupt session command needs its open run" {
  let manager = new_engine_manager("/bin/sh")
  let sink = EventSink(_ => ())
  let settings : @protocol.SessionCommandSettings = {
    system_prompt: None,
    session: "s-missing",
    model: None,
    thinking: None,
    max_steps: None,
    workspace: None,
    approval: None,
  }
  manager.pump = Serving(sessions=Map([]))
  let refused = try {
    ignore(
      session_command(sink, manager, {
        command: Interrupt(
          content=Content([Text("now")]),
          submission_id=Some("s-1"),
        ),
        settings,
        run_id: Some("r-gone"),
      }),
    )
    false
  } catch {
    EngineError(_) => true
    _ => false
  }
  assert_true(refused)
}
