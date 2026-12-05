///|
fn opened_with_history(model : Model, session : String) -> Model raise {
  let host = @interop.ChannelId::Local
  let opened = model.activate(host, session, host.test_project())
  opened.replace_conversation({
    ..opened.active(),
    messages: [
      {
        kind: User(content=Content([Text("history of \{session}")])),
        ts: None,
        sequence: Some(1),
      },
    ],
    watermark: 1,
  })
}

///|
fn held_messages(model : Model, session : String) -> Int32 {
  model
  .find_conversation(@interop.ChannelId::Local, session)
  .map(conv => conv.messages.length())
  .unwrap_or(-1)
}

///|
test "opening conversations keeps the recent transcripts and releases idle older ones" {
  let mut model = test_model()
  for session in ["s1", "s2", "s3", "s4"] {
    model = opened_with_history(model, session)
  }
  // s1 fell out of the three most recent: its records are dropped, but the
  // conversation, its watermark and its standing as begun all stay.
  assert_eq(held_messages(model, "s1"), 0)
  let released = model
    .find_conversation(@interop.ChannelId::Local, "s1")
    .unwrap()
  assert_eq(released.watermark, 1)
  assert_true(released.has_begun())
  assert_true(model.can_reload_transcript(released))
  for session in ["s2", "s3", "s4"] {
    assert_eq(held_messages(model, session), 1)
  }
  // Reopening an older conversation makes it recent again; the next oldest
  // idle one (s2) is released in turn.
  let reopened = model.activate(
    @interop.ChannelId::Local,
    "s1",
    @interop.ChannelId::Local.test_project(),
  )
  assert_eq(reopened.recent_transcripts.map(key => key.session), [
    "s1", "s4", "s3",
  ])
  assert_eq(held_messages(reopened, "s2"), 0)
}

///|
test "a conversation with live work keeps its transcript when it falls out of the recent ones" {
  let mut model = opened_with_history(test_model(), "busy")
  model = model.replace_conversation({
    ..model.active(),
    run: Open(run_id="r1", stage=Opened),
  })
  for session in ["s2", "s3", "s4"] {
    model = opened_with_history(model, session)
  }
  assert_eq(held_messages(model, "busy"), 1)
}
