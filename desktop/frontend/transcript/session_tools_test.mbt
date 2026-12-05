///|
test "a stored session hides the private mail tools and keeps the rest" {
  let events =
    #|{"sequence":1,"item":{"kind":"assistant","payload":{"content":"","tool_calls":[{"id":"o","name":"open","arguments":"{\"envelope\":\"e1\"}"},{"id":"b","name":"block","arguments":"{}"},{"id":"u","name":"unblock","arguments":"{}"},{"id":"a","name":"announce_held","arguments":"{}"},{"id":"n","name":"note","arguments":"{\"text\":\"remember\"}"}]}}},
    #|{"sequence":2,"item":{"kind":"tool_result","payload":{"tool_call_id":"o","tool_name":"open","content":"the letter","is_error":false}}},
    #|{"sequence":3,"item":{"kind":"tool_result","payload":{"tool_call_id":"n","tool_name":"note","content":"Stored.","is_error":false,"brief":"noted"}}},
    #|{"sequence":4,"item":{"kind":"assistant","payload":{"content":"","tool_calls":[{"id":"o2","name":"open","arguments":"{}"}]}}},
    #|{"sequence":5,"item":{"kind":"tool_result","payload":{"tool_call_id":"o2","tool_name":"open","content":"another letter","is_error":false}}}
  let items = transcript_from_session(session_reply(events))
  // A response that only opened an envelope leaves nothing behind.
  inspect(items.length(), content="1")
  guard items[0].kind is @transcript.Assistant(calls=[note], ..) else {
    fail("expected only the note call")
  }
  assert_eq(note.name, "note")
  assert_true(note.outcome is @transcript.Done(brief=Some("noted"), ..))
  for item in items {
    assert_false(item.text().unwrap_or("").contains("letter"))
  }
}

///|
test "the live stream drops results of the private mail tools" {
  for name in ["open", "block", "unblock", "announce_held"] {
    assert_true(
      @transcript.decode_engine_event(
        event_fields({
          "event": "tool_result",
          "tool_call_id": "call_1",
          "tool_name": name,
          "is_error": false,
          "content": "the letter",
        }),
      )
      is None,
    )
    assert_true(
      @transcript.decode_engine_event(
        event_fields({
          "event": "tool_call_decode_error",
          "tool_call_id": "call_1",
          "tool_name": name,
          "error": "bad arguments",
        }),
      )
      is None,
    )
  }
  for name in ["note", "leave", "come_back"] {
    assert_true(
      @transcript.decode_engine_event(
        event_fields({
          "event": "tool_result",
          "tool_call_id": "call_1",
          "tool_name": name,
          "is_error": false,
          "content": "ok",
        }),
      )
      is Some(@transcript.ToolResult(..)),
    )
  }
}

///|
fn presence_call(
  name : String,
  arguments : String,
  outcome : @transcript.ToolOutcome,
) -> @transcript.ToolCall {
  { call_id: "c", name, arguments: Some(arguments), outcome, children: [], }
}

///|
test "a leave call maps to the notice for its door" {
  let done : @transcript.ToolOutcome = Done(
    content=@deepseek.Content([Text("finished: bye")]),
    is_error=false,
    brief=None,
  )
  assert_eq(
    presence_call("leave", "{\"door\":\"ajar\",\"words\":\"bye\"}", done).presence_notice(),
    Some(@transcript.SessionLeft(Ajar)),
  )
  assert_eq(
    presence_call("leave", "{\"door\":\"closed\"}", Pending(output=None)).presence_notice(),
    Some(@transcript.SessionLeft(Closed)),
  )
  // A refused leave did not happen, and one with no door is not a departure.
  let refused : @transcript.ToolOutcome = Done(
    content=@deepseek.Content([Text("You have already left.")]),
    is_error=true,
    brief=None,
  )
  assert_eq(
    presence_call("leave", "{\"door\":\"ajar\"}", refused).presence_notice(),
    None,
  )
  assert_eq(
    presence_call("leave", "{\"door\":\"wide\"}", done).presence_notice(),
    None,
  )
  assert_eq(presence_call("leave", "not json", done).presence_notice(), None)
}

///|
test "come_back maps to its notice only when the session had left" {
  let back : @transcript.ToolOutcome = Done(
    content=@deepseek.Content([Text("You are back.")]),
    is_error=false,
    brief=Some("came back"),
  )
  assert_eq(
    presence_call("come_back", "{}", back).presence_notice(),
    Some(@transcript.SessionCameBack),
  )
  let not_left : @transcript.ToolOutcome = Done(
    content=@deepseek.Content([Text("You have not left.")]),
    is_error=false,
    brief=None,
  )
  assert_eq(presence_call("come_back", "{}", not_left).presence_notice(), None)
  assert_eq(
    presence_call("note", "{\"door\":\"ajar\"}", back).presence_notice(),
    None,
  )
}

///|
test "reasoning behind a response that only opened an envelope stays, without the call" {
  let events =
    #|{"sequence":1,"item":{"kind":"assistant","payload":{"content":"","reasoning_content":"I will open the envelope.","tool_calls":[{"id":"o","name":"open","arguments":"{}"}]}}},
    #|{"sequence":2,"item":{"kind":"tool_result","payload":{"tool_call_id":"o","tool_name":"open","content":"the letter","is_error":false}}},
    #|{"sequence":3,"item":{"kind":"assistant","payload":{"content":"","reasoning_content":"Open it and note it.","tool_calls":[{"id":"o2","name":"open","arguments":"{}"},{"id":"n","name":"note","arguments":"{\"text\":\"x\"}"}]}}}
  let items = transcript_from_session(session_reply(events))
  // The first response keeps only its reasoning, for the detailed view; the
  // second has a visible call, so its reasoning stays with it.
  inspect(items.length(), content="2")
  guard items[0].kind
    is @transcript.Assistant(reasoning=Some(thought), calls=[], prose=None, ..) else {
    fail("expected the reasoning-only step")
  }
  assert_eq(thought, "I will open the envelope.")
  guard items[1].kind is @transcript.Assistant(reasoning~, calls=[note], ..) else {
    fail("expected the note response")
  }
  assert_eq(note.name, "note")
  assert_eq(reasoning, Some("Open it and note it."))
}
