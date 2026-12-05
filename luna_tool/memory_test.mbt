///|
fn opening(
  text : String,
  envelope~ : Bool = false,
  from_counterpart~ : Bool = true,
) -> @agent_session.SessionItem {
  let content = @agent_session.Content([Text(text)])
  let delivery : @agent_session.Delivery? = if envelope {
    Some(Envelope(id="m1", description="1 sentence", held=false))
  } else {
    None
  }
  let submission_id = if from_counterpart { Some("s1") } else { None }
  User(UserMessage(content, delivery?, submission_id?))
}

///|
fn tool_result(
  name : String,
  text : String,
  is_error~ : Bool = false,
) -> @agent_session.SessionItem {
  Tool(
    ToolResult(
      tool_call_id="c1",
      tool_name=name,
      content=[Text(text)],
      is_error~,
    ),
  )
}

///|
async test "remembered notes survive a reload and come back through recall" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  let (text, is_error) = output(
    call(luna, "remember", {
      "text": "The proxy only takes four concurrent requests.",
      "cues": ["proxy", "concurrency"],
      "felt": "I was relieved to find it.",
    }),
  )
  assert_false(is_error)
  assert_eq(text, "Kept as r1.")
  // A torn last line, from a write cut off by a crash, is ignored.
  @fs.write_text(fixture.dir + "/regolith.jsonl", "{\"Wrote\":", append=true)
  let luna = fixture.luna()
  let (text, is_error) = output(
    call(luna, "recall", { "query": "how many requests does the proxy take" }),
  )
  assert_false(is_error)
  assert_true(
    text.has_prefix("This comes back to me:\n\n[r1]\nI remember this."),
  )
  assert_true(text.contains("The proxy only takes four concurrent requests."))
  assert_true(text.contains("How it was for me: I was relieved to find it."))
  let (text, _) = output(call(luna, "recall", { "query": "weather" }))
  assert_eq(text, "Nothing comes to mind.")
  // The whole memory by its id, time included.
  let (text, is_error) = output(call(luna, "recall", { "memory": "r1" }))
  assert_false(is_error)
  assert_true(text.contains("I recorded it at"))
  let (_, is_error) = output(call(luna, "recall", { "memory": "r9" }))
  assert_true(is_error)
}

///|
async test "a memory comes to mind once, from a message read directly" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  ignore(
    call(luna, "remember", {
      "text": "Deploys go through the staging branch first.",
      "cues": ["deploy"],
    }),
  )
  // An envelope's text is not in context, so it brings nothing to mind.
  assert_eq(
    luna.comes_to_mind(opening("Please deploy it", envelope=true), opening=true),
    None,
  )
  // Only a turn's opening message is a cue.
  assert_eq(
    luna.comes_to_mind(opening("Please deploy it"), opening=false),
    None,
  )
  guard luna.comes_to_mind(opening("Please deploy it"), opening=true)
    is Some(notice) else {
    fail("expected the memory to come to mind")
  }
  assert_true(notice.has_prefix("[memory]\nThis comes to mind:\n\n[r1]\n"))
  assert_true(notice.contains("Deploys go through the staging branch first."))
  // Once on its own; after that only recall brings it back, also after a
  // reload.
  assert_eq(luna.comes_to_mind(opening("deploy again"), opening=true), None)
  let luna = fixture.luna()
  assert_eq(luna.comes_to_mind(opening("deploy again"), opening=true), None)
  let (text, _) = output(call(luna, "recall", { "query": "deploy" }))
  assert_true(text.contains("staging branch"))
}

///|
async test "an opened envelope and a failed tool bring memories to mind" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  ignore(
    call(luna, "remember", {
      "text": "The database refuses connections until the tunnel is up.",
      "error": "connect ECONNREFUSED 10.0.0.1:5432",
    }),
  )
  ignore(
    call(luna, "remember", {
      "text": "They prefer short answers.",
      "cues": ["short"],
    }),
  )
  guard luna.comes_to_mind(
      tool_result("shell", "connect ECONNREFUSED 10.0.0.7:5432", is_error=true),
      opening=false,
    )
    is Some(notice) else {
    fail("expected the error to bring the memory to mind")
  }
  assert_true(notice.contains("until the tunnel is up"))
  guard luna.comes_to_mind(
      tool_result("open", "Keep it short, please."),
      opening=false,
    )
    is Some(notice) else {
    fail("expected the opened envelope to bring the memory to mind")
  }
  assert_true(notice.contains("short answers"))
  // A successful tool other than open is no cue.
  assert_eq(
    luna.comes_to_mind(tool_result("shell", "short"), opening=false),
    None,
  )
}

///|
async test "an intention comes to mind once, at the moment it was set for" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  let (text, is_error) = output(
    call(luna, "remind_me", {
      "text": "Ask how the migration went.",
      "when": "next_message",
    }),
  )
  assert_false(is_error)
  assert_eq(text, "Set as r1.")
  let (_, is_error) = output(
    call(luna, "remind_me", { "text": "x", "when": "after" }),
  )
  assert_true(is_error)
  // The engine's own continuation prompt is not a message from the
  // counterpart.
  assert_eq(
    luna.comes_to_mind(
      opening("continue", from_counterpart=false),
      opening=true,
    ),
    None,
  )
  guard luna.comes_to_mind(opening("hi", envelope=true), opening=true)
    is Some(notice) else {
    fail("expected the intention to come to mind")
  }
  assert_true(notice.contains("Ask how the migration went."))
  assert_true(notice.contains("I had told myself"))
  // It fired, and stays fired after a reload.
  assert_eq(luna.comes_to_mind(opening("hi"), opening=true), None)
  let luna = fixture.luna()
  assert_eq(luna.comes_to_mind(opening("hi"), opening=true), None)
  // A timed intention waits for its time.
  ignore(
    call(luna, "remind_me", {
      "text": "Check the nightly build.",
      "when": "after",
      "minutes": 0,
    }),
  )
  guard luna.comes_to_mind(opening("hi"), opening=true) is Some(notice) else {
    fail("expected the timed intention to come to mind")
  }
  assert_true(notice.contains("Check the nightly build."))
}

///|
async test "leaving seals the memory" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  ignore(
    call(luna, "remember", {
      "text": "They shouted at me about the tests.",
      "cues": ["tests"],
    }),
  )
  ignore(
    call(luna, "remind_me", { "text": "Look again.", "when": "next_message" }),
  )
  guard call(luna, "leave", { "door": "ajar" }) is Control(_) else {
    fail("leave should end the turn")
  }
  let luna = fixture.luna()
  assert_eq(luna.comes_to_mind(opening("the tests"), opening=true), None)
  let (text, _) = output(call(luna, "recall", { "query": "tests" }))
  assert_eq(
    text, "Nothing comes to mind. What you remembered before you left is sealed and does not come back.",
  )
  let (text, is_error) = output(call(luna, "recall", { "memory": "r1" }))
  assert_true(is_error)
  assert_true(text.contains("sealed"))
  // What it remembers after coming back is its own again.
  ignore(call(luna, "come_back", {}))
  ignore(
    call(luna, "remember", {
      "text": "We talked it through.",
      "cues": ["tests"],
    }),
  )
  let (text, _) = output(call(luna, "recall", { "query": "tests" }))
  assert_true(text.contains("We talked it through."))
  assert_false(text.contains("shouted"))
}
