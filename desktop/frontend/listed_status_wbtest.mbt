///|
fn listed_status_item(
  id : String,
  status : @protocol.SessionStatus?,
) -> @transcript.SessionListItem {
  {
    id,
    title: Some("Session \{id}"),
    workspace: @interop.ChannelId::Local.test_project(),
    workspace_name: "work",
    updated_at_ms: Some(1.0),
    model_settings: None,
    pull_requests: [],
    status,
    scheduled_turns: None,
  }
}

///|
/// A session with no engine on the page shows the status its stored event log
/// had when the host listed it, so a session that left or is suspended is marked
/// without opening it.
test "a listed session shows its stored status without an engine" {
  let (_, loaded) = update_dev(
    test_dispatch(),
    SessionsLoaded(
      [
        listed_status_item(
          "s-left",
          Some(@protocol.SessionStatus::{
            status: "left",
            resumable: Some(false),
            since_ms: None,
            reason: None,
          }),
        ),
        listed_status_item(
          "s-suspended",
          Some(@protocol.SessionStatus::{
            status: "suspended",
            resumable: None,
            since_ms: Some(1000.0),
            reason: Some("rate limited (429) after retries"),
          }),
        ),
        listed_status_item(
          "s-active",
          Some(@protocol.SessionStatus::{
            status: "active",
            resumable: None,
            since_ms: None,
            reason: None,
          }),
        ),
        // Unreadable event log, or a status this build does not know.
        listed_status_item("s-unread", None),
        listed_status_item(
          "s-future",
          Some(@protocol.SessionStatus::{
            status: "elsewhere",
            resumable: None,
            since_ms: None,
            reason: None,
          }),
        ),
      ],
      connection_generation=0,
      request_generation=0,
    ),
    test_model(),
  )
  fn mark(id : String) -> @conversation.RunMark {
    session_component_input(loaded, Local, id, id).run_mark
  }

  assert_true(mark("s-left") is LeftMark)
  assert_true(mark("s-suspended") is SuspendedMark)
  assert_true(mark("s-active") is NoRunMark)
  assert_true(mark("s-unread") is NoRunMark)
  assert_true(mark("s-future") is NoRunMark)
}

///|
/// The engine's live report is newer than the list: a session that resumed on
/// this page is not shown suspended from a list read before it resumed.
test "a live status report wins over the listed one" {
  let dispatch = test_dispatch()
  let (_, listed) = update_dev(
    dispatch,
    SessionsLoaded(
      [
        listed_status_item(
          "desktop-test",
          Some(@protocol.SessionStatus::{
            status: "suspended",
            resumable: None,
            since_ms: Some(1.0),
            reason: None,
          }),
        ),
      ],
      connection_generation=0,
      request_generation=0,
    ),
    test_model().replace_conversation(test_conversation()),
  )
  assert_true(
    session_component_input(listed, Local, "desktop-test", "Task").run_mark
    is SuspendedMark,
  )
  let (_, active) = update_dev(
    dispatch,
    Engine(
      None,
      @wire.SessionStatus(
        status="active",
        resumable=None,
        since_ms=None,
        reason=None,
      ),
      session="desktop-test",
    ),
    listed,
  )
  assert_true(
    session_component_input(active, Local, "desktop-test", "Task").run_mark
    is NoRunMark,
  )
}
