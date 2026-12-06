///|
test "preview requests reuse the foreground Local file viewer" {
  let model = desktop_model()
  for
    path in [
      "report.pdf", "image.png", "report.docx", "src/main.mbt", "notes.txt",
    ] {
    let ctx = file_ctx(model)
    let request : @protocol.PreviewOpenRequest = {
      session: model.active_session,
      workspace: "/work",
      path,
    }
    let (_, opened) = update(
      test_dispatch(),
      PreviewOpenRequested(request),
      model,
    )
    let expected = @resource.join_relative(ctx.root().unwrap(), Relative(path))
    assert_eq(@dock.active_file(opened.dock_state()), Some(expected))
    assert_eq(opened.file_panel.owner, Some(ctx.owner))
    assert_true(opened.file_panel.docs.contains(expected))
    assert_true(opened.right_panel_open)
    assert_true(opened.pending_previews.is_empty())
  }
  let (_, html) = update(
    test_dispatch(),
    PreviewOpenRequested({
      session: "desktop-test",
      workspace: "/work",
      path: "index.htm",
    }),
    desktop_model(),
  )
  assert_true(@dock.active_browser(html.dock_state()) is Some(_))
  assert_true(html.right_panel_open)
}

///|
test "background previews retain their owner and drain only after returning" {
  let original = desktop_model().replace_conversation({
    ..test_conversation(),
    session_id: "desktop-bg",
  })
  let (_, parked) = update(
    test_dispatch(),
    PreviewOpenRequested({
      session: "desktop-bg",
      workspace: "/work",
      path: "first.txt",
    }),
    original,
  )
  let (_, parked) = update(
    test_dispatch(),
    PreviewOpenRequested({
      session: "desktop-bg",
      workspace: "/work",
      path: "second.txt",
    }),
    parked,
  )
  assert_true(parked.selected_conversation == original.selected_conversation)
  assert_true(parked.docks == original.docks)
  assert_eq(parked.file_panel.owner, original.file_panel.owner)
  let (_, returned) = update(
    test_dispatch(),
    OpenSession(@interop.ChannelId::Local, "desktop-bg"),
    parked,
  )
  assert_eq(
    @dock.active_file(returned.dock_state()),
    @resource.of_path(Local, "/work/first.txt"),
  )
  let (_, drained) = update(test_dispatch(), OpenNextPreview, returned)
  assert_eq(
    @dock.active_file(drained.dock_state()),
    @resource.of_path(Local, "/work/second.txt"),
  )
  assert_true(drained.pending_previews.is_empty())
}

///|
test "preview requests cannot redirect a stale workspace" {
  let host = desktop_model()
  let (_, stale) = update(
    test_dispatch(),
    PreviewOpenRequested({
      session: "desktop-test",
      workspace: "/replaced-worktree",
      path: "index.html",
    }),
    host,
  )
  assert_true(stale.docks == host.docks)
  assert_true(stale.pending_previews.is_empty())
}

///|
test "remote notifications cannot open Local files" {
  let host = desktop_model()
  let (_, ignored) = update(
    test_dispatch(),
    FromDevice(
      Remote("other-device"),
      PreviewRequested({
        session: "desktop-test",
        workspace: "/work",
        path: "report.pdf",
      }),
    ),
    host,
  )
  assert_true(ignored.docks == host.docks)
  assert_true(ignored.pending_previews.is_empty())
}
