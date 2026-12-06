///|
test "dialog updates are pure and late replies cannot cross openings" {
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let source : @protocol.SessionExportPayload = {
    session: "a",
    workspace: "/workspace",
    title: "Conversation A",
    archived: false,
  }
  let model = Model()
  let (_, first) = model.open(source)
  let (_, again) = model.open(source)
  assert_true(first == again)
  assert_true(model.content is None)
  let messages : Array[Msg] = [
    Download,
    Close,
    Downloaded(generation=first.generation, Err(Diagnostic("failed"))),
  ]
  for msg in messages {
    let (_, a) = first.advance(emit, msg)
    let (_, b) = first.advance(emit, msg)
    assert_true(a == b)
  }
  let (_, pending) = first.advance(emit, Download)
  assert_true(pending.content is Some({ operation: Downloading, .. }))
  let (_, ignored) = pending.advance(emit, Download)
  assert_true(ignored == pending)
  let (_, closed) = pending.advance(emit, Close)
  let reply = Downloaded(
    generation=pending.generation,
    Ok({ path: Some("/exports/a.html"), opened: true, }),
  )
  let (_, late) = closed.advance(emit, reply)
  assert_true(late == closed)
  let (_, other) = closed.open({
    ..source,
    session: "b",
    title: "Conversation B",
  })
  let (_, other_pending) = other.advance(emit, Download)
  let (_, stale) = other_pending.advance(emit, reply)
  assert_true(stale == other_pending)
  assert_true(stale.content is Some({ source: { session: "b", .. }, .. }))
}

///|
test "download cancellation and saved but not opened remain distinct" {
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let (_, open) = Model().open({
    session: "a",
    workspace: "/workspace",
    title: "A",
    archived: false,
  })
  let (_, pending) = open.advance(emit, Download)
  for
    result in [
      Ok(@protocol.SessionExportReply::{ path: None, opened: false, }),
      Ok({ path: Some("/exports/a.html"), opened: false, }),
      Ok({ path: Some("/exports/a.html"), opened: true, }),
      Err(Diagnostic("No access")),
    ] {
    let msg = Downloaded(generation=pending.generation, result)
    let (_, done) = pending.advance(emit, msg)
    let (_, again) = pending.advance(emit, msg)
    assert_true(done == again)
    match result {
      Ok({ path: None, .. }) =>
        assert_true(done.content is Some({ operation: Ready, .. }))
      Ok({ opened: false, .. }) =>
        assert_true(
          done.content is Some({ operation: Saved(opened=false, ..), .. }),
        )
      Ok(_) =>
        assert_true(
          done.content is Some({ operation: Saved(opened=true, ..), .. }),
        )
      Err(_) =>
        assert_true(
          done.content
          is Some({ operation: Failed(Diagnostic("No access")), .. }),
        )
    }
  }
}

///|
fn Model::advance(
  self : Model,
  emit : @cmd.Emit[Msg],
  msg : Msg,
) -> (@cmd.Cmd, Model) {
  self.update(emit, msg)
}
