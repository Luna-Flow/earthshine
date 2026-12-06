///|
/// The person's messages that can still be taken back, by sequence. Uses the
/// full history, not the visible transcript page. A message a compaction
/// summary covers stays: the summary was written from it. A retracted message
/// is already folded away and is not in the list.
fn Conversation::editable_messages(self : Conversation) -> Array[Int32] {
  guard self.can_fork() else { return [] }
  let editable : Array[Int32] = []
  for item in self.messages {
    match item.kind {
      User(content~) if item.sequence is Some(sequence) &&
        content.0.all(part => !(part is File(..))) => editable.push(sequence)
      // The engine refuses to take back a message a summary covers, so an
      // earlier message stops being offered once a summary follows it.
      Summary(_) => editable.clear()
      _ => ()
    }
  }
  editable
}

///|
/// A retraction edits the conversation's log between turns. Wait until this
/// conversation is idle, so the message sent with an edit starts its own turn
/// instead of steering the one being taken back.
fn Model::message_edit_busy(self : Model, source : Conversation) -> Bool {
  ignore(self)
  source.is_running() ||
  !(source.controls.compaction is NotCompacting) ||
  !source.shell_commands.is_empty() ||
  !source.queued_inputs.is_empty() ||
  !source.pending_steers.is_empty() ||
  source.pending_semantic_submission is Some(_)
}

///|
/// The conversation a request from the transcript row in `slot` may change,
/// when the message at `sequence` can still be taken back.
fn Model::retractable_conversation(
  self : Model,
  slot : String,
  sequence : Int32,
) -> Conversation? {
  guard self.screen is Chat &&
    self.transcript_slot().map(value => value.key()) == Some(slot) &&
    self.active_conversation() is Some(conv) &&
    !self.message_edit_busy(conv) &&
    conv.editable_messages().contains(sequence) else {
    return None
  }
  Some(conv)
}

///|
/// Take back the message at `sequence` and everything after it. The engine
/// records the retraction in the same session; the transcript folds the
/// retracted part when that record arrives.
fn Model::retract_user_message(
  self : Model,
  emit : @cmd.Emit[Msg],
  slot : String,
  sequence : Int32,
) -> (@cmd.Cmd, Model) {
  guard self.retractable_conversation(slot, sequence) is Some(conv) else {
    return (@cmd.none, self)
  }
  apply_engine_action(
    emit,
    self,
    conv,
    Send(@wire.Retract(from_sequence=sequence.to_int())),
  )
}

///|
/// Edit a sent message: take it back with everything after it, then send the
/// edited draft in the same conversation. Both go down the conversation's
/// ordered command lane, so the engine records the retraction before the new
/// message starts its turn. The root composer keeps whatever was typed there.
fn Model::edit_user_message(
  self : Model,
  emit : @cmd.Emit[Msg],
  slot : String,
  sequence : Int32,
  draft : @composer.Draft,
) -> (@cmd.Cmd, Model) {
  guard !draft.is_blank() &&
    self.retractable_conversation(slot, sequence) is Some(conv) else {
    return (@cmd.none, self)
  }
  let (retract, retracted) = self.retract_user_message(emit, slot, sequence)
  guard retracted.active_conversation() is Some(staged) else {
    return (@cmd.none, self)
  }
  let staged = retracted.replace_conversation({
    ..staged,
    task: draft.task,
    images: draft.images,
    mentions: draft.mentions,
  })
  let (send, sent) = send_active_conversation(emit, staged, restore_draft=false)
  // Only a plain new turn: a draft that first needs a large reference
  // materialized or that would steer a running turn is not an edit.
  guard sent.active_conversation() is Some(after) &&
    after.pending_prompt is Some(_) &&
    after.pending_semantic_submission is None else {
    return (@cmd.none, self)
  }
  (
    @cmd.batch([retract, send]),
    sent.replace_conversation({
      ..after,
      task: conv.task,
      images: conv.images,
      mentions: conv.mentions,
      composer_draft_present: conv.composer_draft_present,
    }),
  )
}

///|
test "message editing waits for its own conversation to be idle" {
  let model = test_model()
  let source = model.active()
  assert_false(model.message_edit_busy(source))
  for phase in ([Requested, Queued, Compacting] : Array[CompactionPhase]) {
    let busy = model.replace_conversation({
      ..source,
      controls: { ..source.controls, compaction: phase, },
    })
    assert_true(busy.message_edit_busy(busy.active()))
  }
  let busy = model.replace_conversation({
    ..source,
    run: Starting(submission_id="pending"),
  })
  assert_true(busy.message_edit_busy(busy.active()))
}

///|
fn edit_fixture() -> Model {
  let model = test_model()
  let source = model.active() catch { _ => panic() }
  model.replace_conversation({
    ..source,
    sync: Synced,
    task: "typed in the composer",
    composer_draft_present: true,
    messages: [
      {
        kind: User(content=Content([Text("first")])),
        sequence: Some(1),
        ts: None,
      },
      { kind: Answer("done"), sequence: Some(4), ts: None, },
      {
        kind: User(content=Content([Text("second")])),
        sequence: Some(5),
        ts: None,
      },
      { kind: Answer("done again"), sequence: Some(7), ts: None, },
    ],
  })
}

///|
test "every standing message after the last summary can be taken back" {
  let model = edit_fixture()
  assert_eq(model.active().editable_messages(), [1, 5])
  let compacted = model.replace_conversation({
    ..model.active(),
    messages: [
      ..model.active().messages,
      { kind: Summary("what happened"), sequence: Some(8), ts: None, },
      {
        kind: User(content=Content([Text("third")])),
        sequence: Some(9),
        ts: None,
      },
    ],
  })
  assert_eq(compacted.active().editable_messages(), [9])
}

///|
test "an edit sends the new text in the same conversation" {
  let model = edit_fixture()
  guard model.transcript_slot() is Some(slot) else { fail("missing slot") }
  let emit = test_dispatch()
  let draft : @composer.Draft = {
    task: "second, revised",
    images: [],
    mentions: [],
  }
  let (_, edited) = model.edit_user_message(emit, slot.key(), 5, draft)
  let conv = edited.active()
  assert_eq(conv.session_id, model.active().session_id)
  assert_true(conv.run is Starting(..))
  assert_true(conv.pending_prompt is Some(_))
  assert_true(edited.conversation_fork is None)
  // The root composer keeps what was typed there.
  assert_eq(conv.task, "typed in the composer")
  assert_true(conv.composer_draft_present)
  // A message that is not offered, a stale row, or a blank draft does nothing.
  for sequence in [4, 6, 99] {
    let (_, same) = model.edit_user_message(emit, slot.key(), sequence, draft)
    assert_true(same.active().run == model.active().run)
  }
  let (_, same) = model.edit_user_message(emit, "stale-slot", 5, draft)
  assert_true(same.active().run == model.active().run)
  let (_, same) = model.edit_user_message(emit, slot.key(), 5, {
    ..draft,
    task: " ",
  })
  assert_true(same.active().run == model.active().run)
  // While a turn runs nothing is taken back.
  let (_, running) = edited.edit_user_message(emit, slot.key(), 1, draft)
  assert_true(running.active().pending_prompt == conv.pending_prompt)
}
