///|
fn transcript(
  items : Array[@agent_session.SessionItem],
) -> @agent_session.Session {
  items.fold(init=Session(SessionId("p-sr-1"), system_prompt="scout"), (
    session,
    item,
  ) => session.append(item))
}

///|
fn save_call(id : String, text : String) -> @deepseek.ToolCall {
  ToolCall(
    id~,
    name=@protocol.PartialReportTool,
    arguments=({ "text": text } : Json).stringify(),
  )
}

///|
test "a partial account keeps the last saved report and the last message" {
  let session = transcript([
    User(UserMessage(Content([Text("find the callers")]))),
    Assistant(
      AssistantMessage("first look", tool_calls=[save_call("c1", "draft one")]),
    ),
    Assistant(
      AssistantMessage("", tool_calls=[save_call("c2", "a.mbt:3 calls f")]),
    ),
    Assistant(AssistantMessage("still reading b.mbt")),
    // A replay restores an answer already recorded; it is not new text.
    Assistant(AssistantMessage("replayed", is_replay=true)),
    Terminal(MaxStepsExhausted),
  ])
  assert_eq(
    @agent_subagent.partial_of(session),
    Some({
      saved: Some("a.mbt:3 calls f"),
      last_message: Some("still reading b.mbt"),
      truncated: false,
    }),
  )
}

///|
test "a plain-text finish is the last message" {
  let session = transcript([
    User(UserMessage(Content([Text("q")]))),
    Assistant(AssistantMessage("working")),
    Terminal(Finished("the answer is in c.mbt:9")),
  ])
  assert_eq(
    @agent_subagent.partial_of(session),
    Some({
      saved: None,
      last_message: Some("the answer is in c.mbt:9"),
      truncated: false,
    }),
  )
}

///|
test "a transcript with no text and no save has no partial account" {
  let session = transcript([
    User(UserMessage(Content([Text("q")]))),
    Assistant(
      AssistantMessage("  ", tool_calls=[
        ToolCall(id="c1", name="mbtx", arguments="{}"),
        // Blank or malformed saves are not saves.
        save_call("c2", " "),
        ToolCall(id="c3", name=@protocol.PartialReportTool, arguments="{"),
      ]),
    ),
    Terminal(ContextYield("full")),
  ])
  assert_eq(@agent_subagent.partial_of(session), None)
}

///|
test "a long partial account is cut and says so" {
  let long = String::make(@protocol.PartialTextChars + 10, 'x')
  let session = transcript([
    User(UserMessage(Content([Text("q")]))),
    Assistant(AssistantMessage("short", tool_calls=[save_call("c1", long)])),
  ])
  guard @agent_subagent.partial_of(session)
    is Some(
      { saved: Some(saved), last_message: Some("short"), truncated: true, },
    ) else {
    fail("expected a cut partial account")
  }
  assert_eq(saved.char_length(), @protocol.PartialTextChars)
  let text = @agent_subagent.describe_partial({
    saved: Some(saved),
    last_message: Some("short"),
    truncated: true,
  })
  assert_true(text.contains("partial report it saved"))
  assert_true(text.contains("its last message:\nshort"))
  assert_true(text.contains("transcript"))
}
