///|
/// A second Back can arrive before the first one's close has unmounted the
/// layer, so each overlay's Back message closes and never reopens.
test "Back's overlay dismissals close and never reopen" {
  let dispatch = test_dispatch()
  let model = test_model()
  for open in [true, false] {
    let (_, sidebar) = update(
      dispatch,
      CloseSidebar,
      model.with_sidebar_open(open),
    )
    assert_false(sidebar.sidebar_open())
    let (_, panel) = update(dispatch, CloseRightPanel, {
      ..model,
      right_panel_open: open,
      right_panel_menu_open: open,
    })
    assert_false(panel.right_panel_open)
    assert_false(panel.right_panel_menu_open)
    let (_, dialog) = update(dispatch, CloseManagementDialog, {
      ..model,
      management_dialog: if open {
        Some(Settings(General))
      } else {
        None
      },
    })
    assert_true(dialog.management_dialog is None)
  }
}

///|
test "the overview is the right panel's Overview tab, and its toggle closes the panel" {
  let dispatch = test_dispatch()
  let model = test_model()
  assert_false(model.overview_tab_shown())
  let (_, shown) = update(dispatch, ToggleOverview, model)
  assert_true(shown.right_panel_open)
  assert_true(shown.dock_state().active is Some(Overview))
  assert_true(shown.overview_tab_shown())
  assert_false({ ..shown, screen: Codex, }.overview_conversation() is Some(_))
  let (_, hidden) = update(dispatch, ToggleOverview, shown)
  assert_false(hidden.overview_tab_shown())
  assert_false(hidden.right_panel_open)
}
