///|
test "history updates are pure and stale completions cannot reopen a dialog" {
  let emit : @cmd.Emit[@session_import.Msg] = @cmd.Emit(_ => @cmd.none)
  let initial = @session_import.Model()
  let (_, opened) = initial.open(target())
  let ready = opened
  assert_true(ready.is_open())
  assert_false(initial.is_open())
  let (_, choosing, _) = ready.update(emit, PickFile)
  let (_, pending, _) = choosing.update(emit, Picked(2, Ok(Some("{}"))))
  let (_, repeated, _) = choosing.update(emit, Picked(2, Ok(Some("{}"))))
  assert_true(pending == repeated)
  let (_, duplicate, _) = pending.update(emit, PickFile)
  assert_true(duplicate == pending)
  let (_, closed, _) = pending.update(emit, Close)
  let (_, stale, _) = closed.update(emit, Imported(3, Ok("import-1")))
  assert_true(stale == closed)
  let (_, next) = closed.open({ ..target(), channel: Remote("other-device"), })
  let (_, stale, _) = next.update(emit, Imported(3, Ok("import-1")))
  assert_true(stale == next)
}

///|
test "cancelled file selection returns to ready and errors permit retry" {
  let emit : @cmd.Emit[@session_import.Msg] = @cmd.Emit(_ => @cmd.none)
  let (_, opened) = @session_import.Model().open(target())
  let ready = opened
  let (_, choosing, _) = ready.update(emit, PickFile)
  let (_, canceled, _) = choosing.update(emit, Picked(2, Ok(None)))
  let (_, choosing_again, _) = canceled.update(emit, PickFile)
  assert_true(choosing_again != canceled)
  let (_, failed, _) = choosing_again.update(
    emit,
    Picked(3, Err(@session_import.Diagnostic("Cannot read file"))),
  )
  let (_, retry, _) = failed.update(emit, PickFile)
  assert_true(retry != failed)
  let (_, duplicate, _) = failed.update(emit, PickFile)
  assert_true(retry == duplicate)
}

///|
fn target() -> @session_import.Target {
  {
    channel: Local,
    connection_generation: 1,
    workspace: "/workspace",
    worktree_of: None,
  }
}
