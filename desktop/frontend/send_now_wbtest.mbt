///|
fn send_now_model() -> Model {
  let model = running_model()
  model.replace_conversation({
    ..running_conversation(),
    queued_inputs: [
      { id: "q1", content: "stop, read this", images: [], },
      { id: "q2", content: "afterwards", images: [], },
    ],
  })
}

///|
fn queued_states(model : Model) -> Array[@composer.QueuedInputState] {
  for component in model.composer_input().presentation.context {
    if component is @composer.QueuedInputPanel(items~, ..) {
      return items.map(item => item.state)
    }
  }
  []
}

///|
test "send now interrupts the open run and the new run takes over" {
  let dispatch = test_dispatch()
  let model = send_now_model()
  assert_true(
    queued_states(model)
    is [
      Queued(send_now_available=true, ..),
      Queued(send_now_available=true, ..),
    ],
  )
  let (_, sending) = update(
    dispatch,
    ComposerAction(
      @composer.QueuedInputSendNowRequested(
        identity=model.composer_input().identity,
        id="q1",
      ),
    ),
    model,
  )
  assert_true(sending.active().run is Open(run_id="r7", stage=Cancelling))
  assert_eq(sending.active().sending_now, Some("q1"))
  // One interruption at a time; the rest of the queue stays queued.
  assert_true(queued_states(sending) is [SendingNow, Queued(..)])
  let (_, interrupted) = update_dev(
    dispatch,
    Finished(run_id="r7", status="aborted", answer=None),
    sending,
  )
  // The host keeps its queue across this abort, so the page does too.
  assert_true(interrupted.active().run is NoRun(..))
  assert_eq(interrupted.active().queued_inputs.map(item => item.id), [
    "q1", "q2",
  ])
  let (_, started) = update_dev(
    dispatch,
    Started(
      run_id="r-next",
      session="desktop-test",
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=None,
      submission_id=Some("q1"),
    ),
    interrupted,
  )
  assert_true(started.active().run is Open(run_id="r-next", ..))
  assert_eq(started.active().sending_now, None)
  assert_eq(started.active().queued_inputs.map(item => item.id), ["q2"])
}

///|
test "an ordinary abort still drops the queue" {
  let (_, stopped) = update_dev(
    test_dispatch(),
    Finished(run_id="r7", status="aborted", answer=None),
    send_now_model(),
  )
  assert_true(stopped.active().queued_inputs.is_empty())
}

///|
test "a refused send now hands the running turn back" {
  let dispatch = test_dispatch()
  let model = send_now_model()
  let (_, sending) = update(
    dispatch,
    ComposerAction(
      @composer.QueuedInputSendNowRequested(
        identity=model.composer_input().identity,
        id="q1",
      ),
    ),
    model,
  )
  let (_, refused) = update_dev(
    dispatch,
    QueueInterruptRejected(
      session="desktop-test",
      submission_id="q1",
      run_id="r7",
      message="Could not send now",
    ),
    sending,
  )
  assert_true(refused.active().run is Open(run_id="r7", stage=AtStep(None)))
  assert_eq(refused.active().sending_now, None)
  assert_eq(refused.active().queued_inputs.map(item => item.id), ["q1", "q2"])
}

///|
test "choosing send now from the follow-up menu ends in the send-now request" {
  let dispatch = test_dispatch()
  let model = running_model()
  assert_true(
    model.composer_input().presentation.primary_action
    is @composer.Running(send_now_available=true, ..),
  )
  let (_, submitted) = update(
    dispatch,
    ComposerAction(
      @composer.FollowupSubmitted(
        identity=model.composer_input().identity,
        draft={ images: [], task: "stop, read this", mentions: [], },
        attachments=[],
        choice=@composer.SendNow,
      ),
    ),
    model,
  )
  // Queued first, through the same path as "Queue next"; the turn keeps
  // running until the host holds the message.
  guard submitted.active().queued_inputs is [queued] else {
    fail("expected the message to be queued")
  }
  assert_eq(submitted.active().sending_now, Some(queued.id))
  assert_true(submitted.active().run is Open(run_id="r7", stage=Opened))
  assert_true(
    submitted.composer_input().presentation.primary_action
    is @composer.Running(send_now_available=false, ..),
  )
  // The accepted addition is what requests the interruption, exactly as the
  // queued row's button does.
  let (_, requested) = update_dev(
    dispatch,
    QueueAccepted(
      session="desktop-test",
      action=QueueAdd(id=queued.id, text="stop, read this", images=[]),
      run_id="r7",
    ),
    submitted,
  )
  assert_true(requested.active().run is Open(run_id="r7", stage=Cancelling))
  assert_true(queued_states(requested) is [SendingNow])
  let (_, interrupted) = update_dev(
    dispatch,
    Finished(run_id="r7", status="aborted", answer=None),
    requested,
  )
  let (_, started) = update_dev(
    dispatch,
    Started(
      run_id="r-next",
      session="desktop-test",
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=None,
      submission_id=Some(queued.id),
    ),
    interrupted,
  )
  assert_true(started.active().run is Open(run_id="r-next", ..))
  assert_true(started.active().queued_inputs.is_empty())
  assert_eq(started.active().sending_now, None)
}

///|
test "a send-now addition the host refuses clears the mark" {
  let dispatch = test_dispatch()
  let model = running_model()
  let (_, submitted) = update(
    dispatch,
    ComposerAction(
      @composer.FollowupSubmitted(
        identity=model.composer_input().identity,
        draft={ images: [], task: "stop, read this", mentions: [], },
        attachments=[],
        choice=@composer.SendNow,
      ),
    ),
    model,
  )
  guard submitted.active().sending_now is Some(id) else {
    fail("expected a send-now mark")
  }
  let (_, refused) = update_dev(
    dispatch,
    QueueAddRejected(session="desktop-test", submission_id=id, run_id="r7"),
    submitted,
  )
  assert_eq(refused.active().sending_now, None)
  assert_true(refused.active().run is Open(run_id="r7", stage=Opened))
}
