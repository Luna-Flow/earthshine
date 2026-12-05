///|
const SentResult : String = "Sent to the person you work with; you are not told whether they read it. What they see follows.\nThe nightly job failed."

///|
fn sent_message_shown(item : @ui.TranscriptItem) -> String {
  match item {
    Response(text) => "response: \{text}"
    ToolCall(_) => "tool row"
    _ => "other"
  }
}

///|
test "a sent message shows as the session's response, not as a raw tool row" {
  // Live: the engine's tool result.
  let live : @event.ToolResultEvent = {
    name: "send",
    content: SentResult,
    is_error: false,
  }
  assert_eq(
    sent_message_shown(tool_item(live)),
    "response: The nightly job failed.",
  )
  // A refused send sent nothing and stays a failed tool row.
  let refused = {
    ..live,
    content: "send needs some text.\nCall send with text.",
    is_error: true,
  }
  assert_eq(sent_message_shown(tool_item(refused)), "tool row")
}

///|
test "a stored send shows its message, and the hidden message tools stay hidden" {
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system")
    .append(
      Assistant(
        AssistantMessage("", tool_calls=[
          ToolCall(
            id="s1",
            name="send",
            arguments="{\"text\":\"The nightly job failed.\"}",
          ),
          ToolCall(
            id="r1",
            name="read_message",
            arguments="{\"message\":\"m1\"}",
          ),
        ]),
      ),
    )
    .append(
      Tool(
        ToolResult(
          tool_call_id="s1",
          tool_name="send",
          content=[Text(SentResult)],
          brief="sent",
        ),
      ),
    )
    .append(
      Tool(
        ToolResult(tool_call_id="r1", tool_name="read_message", content=[
          Text("the letter"),
        ]),
      ),
    )
  let shown = session_transcript_items(session).map(sent_message_shown)
  assert_eq(shown, ["response: The nightly job failed."])
}
