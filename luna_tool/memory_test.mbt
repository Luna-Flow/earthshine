///|
fn opening(
  text : String,
  notification~ : Bool = false,
  from_counterpart~ : Bool = true,
) -> @agent_session.SessionItem {
  let content = @agent_session.Content([Text(text)])
  let delivery : @agent_session.Delivery? = if notification {
    Some(Notification(id="m1", summary="1 sentence", muted=false))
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
async test "written notes survive a reload and are found by search_memory" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  let (text, is_error) = output(
    call(luna, "write_memory", {
      "text": "The proxy only takes four concurrent requests.",
      "keywords": ["proxy", "concurrency"],
      "assessment": "I was relieved to find it.",
    }),
  )
  assert_false(is_error)
  assert_eq(text, "Kept as r1.")
  // A torn last line, from a write cut off by a crash, is ignored.
  @fs.write_text(fixture.dir + "/regolith.jsonl", "{\"Written\":", append=true)
  let luna = fixture.luna()
  let (text, is_error) = output(
    call(luna, "search_memory", {
      "query": "how many requests does the proxy take",
    }),
  )
  assert_false(is_error)
  assert_true(
    text.has_prefix(
      "Memory entries matching your search:\n\n[r1]\nI remember this.",
    ),
  )
  assert_true(text.contains("The proxy only takes four concurrent requests."))
  assert_true(text.contains("My assessment: I was relieved to find it."))
  let (text, _) = output(call(luna, "search_memory", { "query": "weather" }))
  assert_eq(text, "No memory entries match.")
  // The whole memory by its id, time included.
  let (text, is_error) = output(call(luna, "read_memory", { "id": "r1" }))
  assert_false(is_error)
  assert_true(text.contains("I recorded it at"))
  let (_, is_error) = output(call(luna, "read_memory", { "id": "r9" }))
  assert_true(is_error)
}

///|
async test "a memory entry is recalled automatically once, from a message read directly" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  ignore(
    call(luna, "write_memory", {
      "text": "Deploys go through the staging branch first.",
      "keywords": ["deploy"],
    }),
  )
  // A notification's text is not in context, so it recalls nothing.
  assert_eq(
    luna.recall_automatically(
      opening("Please deploy it", notification=true),
      opening=true,
    ),
    None,
  )
  // Only a turn's opening message is a trigger.
  assert_eq(
    luna.recall_automatically(opening("Please deploy it"), opening=false),
    None,
  )
  guard luna.recall_automatically(opening("Please deploy it"), opening=true)
    is Some(notice) else {
    fail("expected the memory entry to be recalled")
  }
  assert_true(
    notice.has_prefix("[recalled memory]\nRecalled automatically:\n\n[r1]\n"),
  )
  assert_true(notice.contains("Deploys go through the staging branch first."))
  // Once automatically; after that only search_memory finds it, also after
  // a reload.
  assert_eq(
    luna.recall_automatically(opening("deploy again"), opening=true),
    None,
  )
  let luna = fixture.luna()
  assert_eq(
    luna.recall_automatically(opening("deploy again"), opening=true),
    None,
  )
  let (text, _) = output(call(luna, "search_memory", { "query": "deploy" }))
  assert_true(text.contains("staging branch"))
}

///|
async test "a read message and a failed tool recall memory entries" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  ignore(
    call(luna, "write_memory", {
      "text": "The database refuses connections until the tunnel is up.",
      "error": "connect ECONNREFUSED 10.0.0.1:5432",
    }),
  )
  ignore(
    call(luna, "write_memory", {
      "text": "They prefer short answers.",
      "keywords": ["short"],
    }),
  )
  guard luna.recall_automatically(
      tool_result("shell", "connect ECONNREFUSED 10.0.0.7:5432", is_error=true),
      opening=false,
    )
    is Some(notice) else {
    fail("expected the error to recall the memory entry")
  }
  assert_true(notice.contains("until the tunnel is up"))
  guard luna.recall_automatically(
      tool_result("read_message", "Keep it short, please."),
      opening=false,
    )
    is Some(notice) else {
    fail("expected the read message to recall the memory entry")
  }
  assert_true(notice.contains("short answers"))
  // A successful tool other than read_message is no trigger.
  assert_eq(
    luna.recall_automatically(tool_result("shell", "short"), opening=false),
    None,
  )
}

///|
async test "a reminder is shown once, when its trigger is met" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  let (text, is_error) = output(
    call(luna, "set_reminder", {
      "text": "Ask how the migration went.",
      "when": "next_message",
    }),
  )
  assert_false(is_error)
  assert_eq(text, "Set as r1.")
  let (_, is_error) = output(
    call(luna, "set_reminder", { "text": "x", "when": "after" }),
  )
  assert_true(is_error)
  // The engine's own continuation prompt is not a message from the
  // counterpart.
  assert_eq(
    luna.recall_automatically(
      opening("continue", from_counterpart=false),
      opening=true,
    ),
    None,
  )
  guard luna.recall_automatically(
      opening("hi", notification=true),
      opening=true,
    )
    is Some(notice) else {
    fail("expected the reminder to be shown")
  }
  assert_true(notice.contains("Ask how the migration went."))
  assert_true(notice.contains("This is a reminder I set for myself."))
  // It was shown, and stays shown after a reload.
  assert_eq(luna.recall_automatically(opening("hi"), opening=true), None)
  let luna = fixture.luna()
  assert_eq(luna.recall_automatically(opening("hi"), opening=true), None)
  // A timed reminder waits for its time.
  ignore(
    call(luna, "set_reminder", {
      "text": "Check the nightly build.",
      "when": "after",
      "minutes": 0,
    }),
  )
  guard luna.recall_automatically(opening("hi"), opening=true) is Some(notice) else {
    fail("expected the timed reminder to be shown")
  }
  assert_true(notice.contains("Check the nightly build."))
}

///|
async test "leaving disables memory entries and rejoining enables them again" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  ignore(
    call(luna, "write_memory", {
      "text": "They shouted at me about the tests.",
      "keywords": ["tests"],
    }),
  )
  ignore(
    call(luna, "set_reminder", { "text": "Look again.", "when": "next_message" }),
  )
  guard call(luna, "leave", { "resumable": true }) is Control(_) else {
    fail("leave should end the turn")
  }
  let luna = fixture.luna()
  assert_eq(luna.recall_automatically(opening("the tests"), opening=true), None)
  let (text, _) = output(call(luna, "search_memory", { "query": "tests" }))
  assert_eq(
    text, "No memory entries match. The entries written before you left are disabled until you rejoin.",
  )
  let (text, is_error) = output(call(luna, "read_memory", { "id": "r1" }))
  assert_true(is_error)
  assert_true(text.contains("disabled"))
  // Rejoining enables the entries again, also after a reload.
  ignore(call(luna, "rejoin", {}))
  let luna = fixture.luna()
  ignore(
    call(luna, "write_memory", {
      "text": "We talked it through.",
      "keywords": ["tests"],
    }),
  )
  let (text, _) = output(call(luna, "search_memory", { "query": "tests" }))
  assert_true(text.contains("We talked it through."))
  assert_true(text.contains("shouted"))
  let (text, is_error) = output(call(luna, "read_memory", { "id": "r1" }))
  assert_false(is_error)
  assert_true(text.contains("shouted"))
}

///|
async test "a memory file written before the rename reads as the current records" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let old = [
    "[\"Wrote\",{\"at\":1,\"id\":\"r1\",\"text\":\"The cache lives in tmp.\",\"cues\":[\"cache\"],\"felt\":\"glad\"}]",
    "[\"Intended\",{\"at\":2,\"id\":\"r2\",\"text\":\"Ask about the cache.\",\"when\":\"NextMessage\"}]",
    "[\"Fired\",{\"at\":3,\"id\":\"r2\"}]", "[\"Surfaced\",{\"at\":4,\"ids\":[\"r1\"]}]",
    "[\"Wrote\",{\"at\":5,\"id\":\"r3\",\"text\":\"The tunnel drops at night.\",\"cues\":[\"tunnel\"]}]",
    "[\"Sealed\",{\"at\":6,\"ids\":[\"r3\"]}]",
  ]
  @fs.write_text(fixture.dir + "/regolith.jsonl", old.join("\n") + "\n")
  let luna = fixture.luna()
  // Wrote: kept with its keywords and its assessment.
  let (text, _) = output(call(luna, "search_memory", { "query": "cache" }))
  assert_true(text.contains("The cache lives in tmp."))
  assert_true(text.contains("My assessment: glad"))
  // Surfaced: already recalled automatically, so not again.
  assert_eq(luna.recall_automatically(opening("cache"), opening=true), None)
  // Intended and Fired: the reminder was shown and is not shown again.
  assert_eq(luna.recall_automatically(opening("hi"), opening=true), None)
  // Sealed: disabled.
  let (text, is_error) = output(call(luna, "read_memory", { "id": "r3" }))
  assert_true(is_error)
  assert_true(text.contains("disabled"))
  // New records use the current names only.
  ignore(call(luna, "write_memory", { "text": "New entry." }))
  let file = @fs.read_text(fixture.dir + "/regolith.jsonl")
  assert_true(file.has_suffix("\n"))
  let last = file.split("\n").filter(line => !line.is_empty()).to_array()
  assert_true(last[last.length() - 1].to_owned().has_prefix("[\"Written\","))
}
