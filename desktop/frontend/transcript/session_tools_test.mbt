///|
test "a stored session hides the hidden message tools and keeps the rest" {
  let events =
    #|{"sequence":1,"item":{"kind":"assistant","payload":{"content":"","tool_calls":[{"id":"o","name":"read_message","arguments":"{\"message\":\"m1\"}"},{"id":"b","name":"mute","arguments":"{}"},{"id":"u","name":"unmute","arguments":"{}"},{"id":"a","name":"list_muted","arguments":"{}"},{"id":"n","name":"log","arguments":"{\"text\":\"remember\"}"}]}}},
    #|{"sequence":2,"item":{"kind":"tool_result","payload":{"tool_call_id":"o","tool_name":"read_message","content":"the letter","is_error":false}}},
    #|{"sequence":3,"item":{"kind":"tool_result","payload":{"tool_call_id":"n","tool_name":"log","content":"Stored.","is_error":false,"brief":"logged"}}},
    #|{"sequence":4,"item":{"kind":"assistant","payload":{"content":"","tool_calls":[{"id":"o2","name":"read_message","arguments":"{}"}]}}},
    #|{"sequence":5,"item":{"kind":"tool_result","payload":{"tool_call_id":"o2","tool_name":"read_message","content":"another letter","is_error":false}}}
  let items = transcript_from_session(session_reply(events))
  // A response that only read a message leaves nothing behind.
  inspect(items.length(), content="1")
  guard items[0].kind is @transcript.Assistant(calls=[note], ..) else {
    fail("expected only the log call")
  }
  assert_eq(note.name, "log")
  assert_true(note.outcome is @transcript.Done(brief=Some("logged"), ..))
  for item in items {
    assert_false(item.text().unwrap_or("").contains("letter"))
  }
}

///|
test "the live stream drops results of the hidden message tools" {
  for
    name in [
      "read_message", "mute", "unmute", "list_muted", "end_turn", "write_memory",
      "search_memory", "read_memory", "search_journal", "set_reminder", "set_schedule",
      // Names stored before the glossary rename.
       "open", "block", "unblock", "announce_held", "remember", "recall", "remind_me",
    ] {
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
  for name in ["log", "leave", "rejoin"] {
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
test "a leave call maps to the notice for whether it is resumable" {
  let done : @transcript.ToolOutcome = Done(
    content=@deepseek.Content([Text("finished: bye")]),
    is_error=false,
    brief=None,
  )
  assert_eq(
    presence_call(
      "leave", "{\"resumable\":true,\"final_message\":\"bye\"}", done,
    ).presence_notice(),
    Some(@transcript.SessionLeft(resumable=true)),
  )
  assert_eq(
    presence_call("leave", "{\"resumable\":false}", Pending(output=None)).presence_notice(),
    Some(@transcript.SessionLeft(resumable=false)),
  )
  // A refused leave did not happen, and one without resumable is not a
  // departure.
  let refused : @transcript.ToolOutcome = Done(
    content=@deepseek.Content([Text("You have already left.")]),
    is_error=true,
    brief=None,
  )
  assert_eq(
    presence_call("leave", "{\"resumable\":true}", refused).presence_notice(),
    None,
  )
  assert_eq(
    presence_call("leave", "{\"resumable\":\"maybe\"}", done).presence_notice(),
    None,
  )
  assert_eq(presence_call("leave", "not json", done).presence_notice(), None)
}

///|
test "rejoin maps to its notice only when the session had left" {
  let back : @transcript.ToolOutcome = Done(
    content=@deepseek.Content([Text("You have rejoined.")]),
    is_error=false,
    brief=Some("rejoined"),
  )
  assert_eq(
    presence_call("rejoin", "{}", back).presence_notice(),
    Some(@transcript.SessionRejoined),
  )
  let not_left : @transcript.ToolOutcome = Done(
    content=@deepseek.Content([Text("You have not left.")]),
    is_error=false,
    brief=None,
  )
  assert_eq(presence_call("rejoin", "{}", not_left).presence_notice(), None)
  assert_eq(
    presence_call("log", "{\"resumable\":true}", back).presence_notice(),
    None,
  )
}

///|
test "reasoning behind a response that only read a message stays, without the call" {
  let events =
    #|{"sequence":1,"item":{"kind":"assistant","payload":{"content":"","reasoning_content":"I will read the message.","tool_calls":[{"id":"o","name":"read_message","arguments":"{}"}]}}},
    #|{"sequence":2,"item":{"kind":"tool_result","payload":{"tool_call_id":"o","tool_name":"read_message","content":"the letter","is_error":false}}},
    #|{"sequence":3,"item":{"kind":"assistant","payload":{"content":"","reasoning_content":"Read it and log it.","tool_calls":[{"id":"o2","name":"read_message","arguments":"{}"},{"id":"n","name":"log","arguments":"{\"text\":\"x\"}"}]}}}
  let items = transcript_from_session(session_reply(events))
  // The first response keeps only its reasoning, for the detailed view; the
  // second has a visible call, so its reasoning stays with it.
  inspect(items.length(), content="2")
  guard items[0].kind
    is @transcript.Assistant(reasoning=Some(thought), calls=[], prose=None, ..) else {
    fail("expected the reasoning-only step")
  }
  assert_eq(thought, "I will read the message.")
  guard items[1].kind is @transcript.Assistant(reasoning~, calls=[note], ..) else {
    fail("expected the log response")
  }
  assert_eq(note.name, "log")
  assert_eq(reasoning, Some("Read it and log it."))
}

///|
/// Transcripts stored before the glossary rename used `leave` with a `door`
/// and `come_back`; they read as the same notices.
test "leave and come_back calls stored before the rename keep their notices" {
  let done : @transcript.ToolOutcome = Done(
    content=@deepseek.Content([Text("finished: bye")]),
    is_error=false,
    brief=None,
  )
  assert_eq(
    presence_call("leave", "{\"door\":\"ajar\",\"words\":\"bye\"}", done).presence_notice(),
    Some(@transcript.SessionLeft(resumable=true)),
  )
  assert_eq(
    presence_call("leave", "{\"door\":\"closed\"}", done).presence_notice(),
    Some(@transcript.SessionLeft(resumable=false)),
  )
  let back : @transcript.ToolOutcome = Done(
    content=@deepseek.Content([Text("You are back.")]),
    is_error=false,
    brief=Some("came back"),
  )
  assert_eq(
    presence_call("come_back", "{}", back).presence_notice(),
    Some(@transcript.SessionRejoined),
  )
}

///|
test "a turn ended with end_turn leaves only the person's message" {
  let events =
    #|{"sequence":1,"item":{"kind":"user","payload":{"content":"just listening"}}},
    #|{"sequence":2,"item":{"kind":"assistant","payload":{"content":"","tool_calls":[{"id":"e","name":"end_turn","arguments":"{}"}]}}},
    #|{"sequence":3,"item":{"kind":"tool_result","payload":{"tool_call_id":"e","tool_name":"end_turn","content":"finished: ","is_error":false}}},
    #|{"sequence":4,"item":{"kind":"terminal","payload":{"kind":"finished","message":""}}}
  let items = transcript_from_session(session_reply(events))
  // Only the person's message and the turn's boundary remain: no reply, no
  // tool row, no error.
  inspect(items.length(), content="2")
  assert_true(items[0].kind is @transcript.User(..))
  assert_true(items[1].kind is @transcript.TurnEnd)
}

///|
test "a stored send in a scheduled turn projects to the message the person saw" {
  let events =
    #|{"sequence":1,"item":{"kind":"user","payload":{"content":"[scheduled turn]\nThis is a scheduled turn: time of your own."}}},
    #|{"sequence":2,"item":{"kind":"assistant","payload":{"content":"","tool_calls":[{"id":"s1","name":"send","arguments":"{\"text\":\"The nightly job failed.\"}"}]}}},
    #|{"sequence":3,"item":{"kind":"tool_result","payload":{"tool_call_id":"s1","tool_name":"send","content":"Sent to the person you work with; you are not told whether they read it. What they see follows.\nThe nightly job failed.","is_error":false,"brief":"sent"}}},
    #|{"sequence":4,"item":{"kind":"terminal","payload":{"kind":"finished","message":""}}}
  let items = transcript_from_session(session_reply(events))
  assert_true(
    items[0].kind
    is @transcript.Notice(label=@transcript.ScheduledTurnNoticeLabel, ..),
  )
  guard items[1].kind is @transcript.Assistant(calls=[call], ..) else {
    fail("expected the send call")
  }
  assert_eq(call.sent_message(), Some("The nightly job failed."))
  // The live stream keeps a send's result: it is the person's to see.
  assert_true(
    @transcript.decode_engine_event(
      event_fields({
        "event": "tool_result",
        "tool_call_id": "s1",
        "tool_name": "send",
        "is_error": false,
        "content": "Sent.\nHello.",
      }),
    )
    is Some(_),
  )
}
