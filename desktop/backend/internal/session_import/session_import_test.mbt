///|
fn dataset(events? : String) -> String {
  let session = @agent_session.Session(
    SessionId("original"),
    system_prompt="old workspace",
  ).append(User(UserMessage(Content([Text("Hello from imported history")]))))
  let header : @log.SessionFileHeader = {
    id: "original",
    system_prompt: "old workspace",
  }
  let text = StringBuilder()
  text.write_string(ToJson::to_json(header).stringify() + "\n")
  for event in session.events() {
    text.write_string(ToJson::to_json(event).stringify() + "\n")
  }
  let events = events.unwrap_or(text.to_string())
  @viz_export.StandaloneExport("", "").json([
    @viz_export.Session(
      key="session-0",
      id="original",
      root="/original/workspace/.earthshine",
      root_label="old",
      is_marker=true,
      last_active=None,
      first_prompt="Imported test",
      events~,
    ),
    @viz_export.Session(
      key="session-1",
      id="original-sr-1",
      root="/original/workspace/.earthshine",
      root_label="old",
      is_marker=true,
      last_active=None,
      first_prompt="Child",
      events=events.replace_all(old="original", new="original-sr-1"),
    ),
  ])
}

///|
test "JSON import prepares independent ordinary sessions and their children" {
  let source = dataset()
  let records = @session_import.prepare(source)
  assert_eq(records.length(), 2)
  assert_eq(records[0].title, "Imported test")
  assert_true(
    records[0].session.id() != @session_import.prepare(source)[0].session.id(),
  )
  assert_eq(records[0].session.system_prompt(), "old workspace")
  assert_eq(records[0].session.last_sequence(), 1)
  assert_eq(
    records[1].session.id().value(),
    records[0].session.id().value() + "-sr-1",
  )
}

///|
test "invalid JSON and incomplete logs are rejected before writing" {
  for
    text in [
      "not json",
      "{}",
      "[]",
      dataset(events="{\"version\":2,\"id\":\"x\",\"system_prompt\":\"\"}\n"),
      dataset(
        events="{\"version\":1,\"id\":\"x\",\"system_prompt\":\"\"}\n{partial",
      ),
      dataset().replace_all(
        old="original-sr-1",
        new="original-sr-1/../../elsewhere",
      ),
    ] {
    let refused = try {
      ignore(@session_import.prepare(text))
      false
    } catch {
      _ => true
    }
    assert_true(refused)
  }
}
