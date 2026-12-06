///|
/// Append `item` to the fixture's session at `ms`; returns its sequence.
fn Fixture::push(
  self : Fixture,
  item : @agent_session.SessionItem,
  ms~ : Int64 = 0L,
) -> Int32 {
  self.session.val = self.session.val.append(item, unix_ms=ms)
  self.session.val.last_sequence()
}

///|
fn person(text : String) -> @agent_session.SessionItem {
  User(UserMessage(Content([Text(text)]), submission_id="s"))
}

///|
fn reply(text : String) -> @agent_session.SessionItem {
  Assistant(AssistantMessage(text))
}

///|
fn calls(name : String, arguments : String) -> @agent_session.SessionItem {
  Assistant(
    AssistantMessage("", tool_calls=[
      ToolCall(id="call-\{name}", name~, arguments~),
    ]),
  )
}

///|
fn returned(name : String, text : String) -> @agent_session.SessionItem {
  Tool(
    ToolResult(tool_call_id="call-\{name}", tool_name=name, content=[Text(text)]),
  )
}

///|
async test "a note records the turns it came from, and old records have none" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  // A line written before notes recorded their turns.
  @fs.write_text(
    fixture.dir + "/regolith.jsonl",
    "[\"Written\",{\"at\":1,\"id\":\"r1\",\"text\":\"The cache lives in tmp.\",\"keywords\":[\"cache\"]}]\n",
  )
  for i in 0..<6 {
    ignore(fixture.push(person("message \{i}")))
  }
  let luna = fixture.luna()
  luna.memory.set_compact_range(Some({ from_seq: 2, to_seq: 4, }))
  ignore(
    call(luna, "write_memory", { "text": "We settled on the blue theme." }),
  )
  luna.memory.set_compact_range(None)
  ignore(call(luna, "write_memory", { "text": "An ordinary note." }))
  let explicit = luna.memory.write("Written with turns.", turns={
    from_seq: 5,
    to_seq: 6,
  })
  assert_eq(explicit, "r4")
  // The range survives a reload.
  let luna = fixture.luna()
  assert_eq(
    luna.memory.kept_from({ from_seq: 3, to_seq: 3, }).map(m => m.id.value),
    ["r2"],
  )
  assert_true(
    luna.memory.kept_from({ from_seq: 3, to_seq: 3, })[0].core ==
    "We settled on the blue theme.",
  )
  assert_eq(
    luna.memory.kept_from({ from_seq: 6, to_seq: 9, }).map(m => m.id.value),
    ["r3", "r4"],
  )
  // The old note reads as before, with no original text.
  let (text, is_error) = output(call(luna, "read_memory", { "id": "r1" }))
  assert_false(is_error)
  assert_true(text.contains("The cache lives in tmp."))
  assert_false(text.contains("original text"))
  let (text, _) = output(call(luna, "read_memory", { "id": "r2" }))
  assert_true(text.contains("[your counterpart, event 2]\nmessage 1"))
  assert_true(text.contains("[your counterpart, event 4]\nmessage 3"))
  assert_false(text.contains("message 0"))
  assert_false(text.contains("message 4"))
  // The file holds the range as numbers.
  let file = @fs.read_text(fixture.dir + "/regolith.jsonl")
  assert_true(
    file.contains("\"turns\":{\"from_sequence\":2,\"to_sequence\":4}"),
  )
}

///|
async test "kept_from gives the notes written during a range" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  ignore(fixture.push(person("first")))
  ignore(fixture.push(calls("write_memory", "{}")))
  ignore(call(luna, "write_memory", { "text": "Noted during event two." }))
  ignore(fixture.push(returned("write_memory", "Kept as r1.")))
  ignore(fixture.push(person("later")))
  ignore(call(luna, "write_memory", { "text": "Noted at event four." }))
  assert_eq(
    luna.memory.kept_from({ from_seq: 1, to_seq: 3, }).map(m => m.core),
    ["Noted during event two."],
  )
  assert_eq(
    fixture.luna().memory.kept_from({ from_seq: 4, to_seq: 4, }).length(),
    1,
  )
  assert_eq(luna.memory.kept_from({ from_seq: 5, to_seq: 9, }).length(), 0)
}

///|
async test "read_memory pages through the original turns, retracted events left out" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  ignore(fixture.push(person("Could you check the proxy?"), ms=60_000L))
  ignore(fixture.push(calls("shell", "{\"command\":\"curl proxy\"}")))
  ignore(fixture.push(returned("shell", "502 Bad Gateway")))
  let long = "x".repeat(7000)
  ignore(fixture.push(reply(long)))
  let secret = fixture.push(person("my password is hunter2"))
  fixture.session.val = fixture.session.val.append(
    fixture.session.val.retraction_item(from_sequence=secret),
  )
  let luna = fixture.luna()
  let id = luna.memory.write("The proxy was down.", turns={
    from_seq: 1,
    to_seq: secret,
  })
  let (first, is_error) = output(call(luna, "read_memory", { "id": id }))
  assert_false(is_error)
  assert_true(first.contains("The proxy was down."))
  assert_true(first.contains("Page 1 of 2:"))
  assert_true(
    first.contains(
      "[your counterpart, event 1, 1970-01-01 00:01 UTC]\nCould you check the proxy?",
    ),
  )
  assert_true(
    first.contains("[you called shell, event 2]\n{\"command\":\"curl proxy\"}"),
  )
  assert_true(first.contains("[shell returned, event 3]\n502 Bad Gateway"))
  assert_true(
    first.contains(
      "The next page: read_memory with {\"id\": \"\{id}\", \"page\": 2}.",
    ),
  )
  let (second, is_error) = output(
    call(luna, "read_memory", { "id": id, "page": 2 }),
  )
  assert_false(is_error)
  assert_true(second.contains("Page 2 of 2:"))
  assert_false(second.contains("The next page"))
  // Walking the pages gives the whole text; the retracted event is in none.
  let xs = (first + second).iter().filter(c => c == 'x').count()
  assert_true(xs >= 7000)
  assert_false(first.contains("hunter2"))
  assert_false(second.contains("hunter2"))
  let (_, is_error) = output(call(luna, "read_memory", { "id": id, "page": 3 }))
  assert_true(is_error)
}

///|
async test "search_journal finds exact words, oldest first, without retracted events" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  ignore(fixture.push(person("The Staging deploy failed again."), ms=120_000L))
  ignore(fixture.push(reply("I will look at the deploy logs.")))
  ignore(
    fixture.push(calls("shell", "{\"command\":\"tail staging/deploy.log\"}")),
  )
  ignore(fixture.push(returned("shell", "error: staging disk full")))
  ignore(fixture.push(reply("Nothing about it here.")))
  let secret = fixture.push(person("staging deploy password is hunter2"))
  fixture.session.val = fixture.session.val.append(
    fixture.session.val.retraction_item(from_sequence=secret),
  )
  let luna = fixture.luna()
  // The call that searches is in the session already; it is not found.
  ignore(
    fixture.push(calls("search_journal", "{\"query\":\"staging deploy\"}")),
  )
  let (text, is_error) = output(
    call(luna, "search_journal", { "query": "STAGING   deploy" }),
  )
  assert_false(is_error)
  assert_eq(
    text,
    (
      #|2 event(s) of your conversation contain all of "staging", "deploy", oldest first. Page 1 of 1:
      #|
      #|[your counterpart, event 1, 1970-01-01 00:02 UTC] The Staging deploy failed again.
      #|
      #|[you called shell, event 3] {"command":"tail staging/deploy.log"}
    ),
  )
  let (text, _) = output(call(luna, "search_journal", { "query": "weather" }))
  assert_true(text.has_prefix("No event of your conversation contains all of"))
  let (_, is_error) = output(call(luna, "search_journal", { "query": "   " }))
  assert_true(is_error)
}

///|
async test "search_journal lists its matches a page at a time" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  for i in 1..<=23 {
    ignore(fixture.push(reply("step \{i} of the migration")))
  }
  let luna = fixture.luna()
  let (first, _) = output(
    call(luna, "search_journal", { "query": "migration" }),
  )
  assert_true(first.contains("23 event(s)"))
  assert_true(first.contains("Page 1 of 3:"))
  assert_true(first.contains("[you, event 1] step 1 of"))
  assert_true(first.contains("[you, event 10] step 10 of"))
  assert_false(first.contains("[you, event 11]"))
  assert_true(
    first.contains(
      "The next page: search_journal with {\"query\": \"migration\", \"page\": 2}.",
    ),
  )
  let (last, is_error) = output(
    call(luna, "search_journal", { "query": "migration", "page": 3 }),
  )
  assert_false(is_error)
  assert_true(last.contains("Page 3 of 3:"))
  assert_true(last.contains("[you, event 21]"))
  assert_true(last.contains("[you, event 23]"))
  assert_false(last.contains("[you, event 20]"))
  assert_false(last.contains("The next page"))
  let (_, is_error) = output(
    call(luna, "search_journal", { "query": "migration", "page": 4 }),
  )
  assert_true(is_error)
}

///|
async test "compact_window lists what was kept and marks new notes until the move" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  ignore(fixture.push(person("first")))
  ignore(call(luna, "write_memory", { "text": "Kept before the compact." }))
  ignore(fixture.push(person("second")))
  ignore(fixture.push(person("third")))
  assert_eq(luna.compact_window(1, 2), "- [r1] Kept before the compact.")
  ignore(call(luna, "write_memory", { "text": "Kept in reply." }))
  luna.window_moved()
  ignore(call(luna, "write_memory", { "text": "Kept after the move." }))
  // The reply records events 1..2; the later note does not.
  assert_eq(
    fixture.luna().memory
    .kept_from({ from_seq: 1, to_seq: 2, })
    .map(m => m.core),
    ["Kept before the compact.", "Kept in reply."],
  )
  assert_eq(luna.compact_window(9, 9), "")
}
