// The Earthshine relay provides sign-in, devices and push, but no Cloud and
// no shares (`@cloud_client.cloud_available()`, `SharingAvailable`). These
// tests pin what a signed-in user can reach without them.

///|
fn signed_in_without_cloud() -> Model {
  {
    ..test_model(),
    account: Some({
      token: "ts_fixture",
      user: { user_id: "fixture-user", login: "octocat", avatar_url: "", },
    }),
    is_desktop: true,
  }
}

///|
test "without Cloud the sidebar offers only Work where Work exists" {
  let model = signed_in_without_cloud()
  assert_false(model.sidebar_component_input().chat_available)
  let (_, picked) = update(
    test_dispatch(),
    SidebarModeSelected(ChatMode),
    model,
  )
  assert_true(picked.sidebar_mode is WorkMode)
  assert_false(picked.cloud_selected())
  // A stored Chat pick reads as Work.
  let (_, loaded) = update(test_dispatch(), SidebarModeLoaded(ChatMode), model)
  assert_true(loaded.sidebar_mode is WorkMode)
}

///|
test "without Cloud a page with no Work keeps the Chat list for signing in" {
  let model = {
    ..console_test_model(),
    console: empty_console_state(None, None),
  }
  assert_false(model.work_available())
  assert_true(model.sidebar_component_input().chat_available)
  assert_true(model.sidebar_mode is ChatMode)
}

///|
test "without Cloud the signed-in account opens no Cloud chat" {
  let model = signed_in_without_cloud()
  assert_true(model.cloud_account() is None)
  assert_true(model.cloud_skills_access() is None)
  // An account change starts no Cloud list request.
  let (_, changed) = update(
    test_dispatch(),
    CloudAction(@cloud.AccountChanged(Some("fixture-user"))),
    model,
  )
  assert_true(changed.cloud.list_status is Idle)
  assert_eq(changed.cloud.sequence, model.cloud.sequence)
  // The new-chat command starts a Work chat, never a Cloud draft.
  let (_, fresh) = update(test_dispatch(), NewChatRequested, changed)
  assert_true(fresh.cloud_draft_identity() is None)
  assert_false(fresh.cloud_selected())
}
