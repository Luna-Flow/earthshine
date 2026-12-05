///|
fn listed_life_item(
  id : String,
  life : @protocol.SessionLife?,
) -> @transcript.SessionListItem {
  {
    id,
    title: Some("Session \{id}"),
    workspace: @interop.ChannelId::Local.test_project(),
    workspace_name: "work",
    updated_at_ms: Some(1.0),
    model_settings: None,
    pull_requests: [],
    life,
  }
}

///|
/// A session with no engine on the page shows the status its stored journal
/// had when the host listed it, so a session that left or sleeps is marked
/// without opening it.
test "a listed session shows its stored status without an engine" {
  let (_, loaded) = update_dev(
    test_dispatch(),
    SessionsLoaded(
      [
        listed_life_item(
          "s-left",
          Some(@protocol.SessionLife::{
            state: "left_closed",
            since_ms: None,
            cause: None,
          }),
        ),
        listed_life_item(
          "s-asleep",
          Some(@protocol.SessionLife::{
            state: "asleep",
            since_ms: Some(1000.0),
            cause: Some("rate limited (429) after retries"),
          }),
        ),
        listed_life_item(
          "s-awake",
          Some(@protocol.SessionLife::{
            state: "awake",
            since_ms: None,
            cause: None,
          }),
        ),
        // Unreadable journal, or a state this build does not know.
        listed_life_item("s-unread", None),
        listed_life_item(
          "s-future",
          Some(@protocol.SessionLife::{
            state: "elsewhere",
            since_ms: None,
            cause: None,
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
  assert_true(mark("s-asleep") is AsleepMark)
  assert_true(mark("s-awake") is NoRunMark)
  assert_true(mark("s-unread") is NoRunMark)
  assert_true(mark("s-future") is NoRunMark)
}

///|
/// The engine's live report is newer than the list: a session that woke on
/// this page is not shown asleep from a list read before it woke.
test "a live status report wins over the listed one" {
  let dispatch = test_dispatch()
  let (_, listed) = update_dev(
    dispatch,
    SessionsLoaded(
      [
        listed_life_item(
          "desktop-test",
          Some(@protocol.SessionLife::{
            state: "asleep",
            since_ms: Some(1.0),
            cause: None,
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
    is AsleepMark,
  )
  let (_, awake) = update_dev(
    dispatch,
    Engine(
      None,
      @wire.SessionLife(state="awake", since_ms=None, cause=None),
      session="desktop-test",
    ),
    listed,
  )
  assert_true(
    session_component_input(awake, Local, "desktop-test", "Task").run_mark
    is NoRunMark,
  )
}
