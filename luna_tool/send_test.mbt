///|
fn sent_events(
  events : Array[@luna_tool.LunaEvent],
) -> Array[@luna_tool.LunaEvent] {
  events.filter(event => event is MessageSent(..))
}

///|
async test "send refuses an empty message and records nothing" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  let cases : Array[Json] = [{ "text": "" }, { "text": "  \n " }, {}]
  for arguments in cases {
    let (text, is_error) = output(call(luna, "send", arguments))
    assert_true(is_error)
    assert_true(text.contains("an empty message is not sent"))
  }
  assert_eq(@luna_tool.read_journal(fixture.dir + "/luna.jsonl"), [])
}

///|
async test "send records the message and returns it as the person sees it" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  let action = call(luna, "send", { "text": "The build is green again." })
  guard action is Respond(result) else { fail("expected a response") }
  assert_false(result.is_error)
  assert_eq(result.brief, Some("sent"))
  assert_eq(
    @luna_tool.sent_message(result.content),
    Some("The build is green again."),
  )
  // `to` may name the counterpart, the only recipient there is.
  let (_, is_error) = output(
    call(luna, "send", { "to": "counterpart", "text": "Also, hello." }),
  )
  assert_false(is_error)
  assert_eq(@luna_tool.read_journal(fixture.dir + "/luna.jsonl"), [
    MessageSent(at=1000.0, to="counterpart", chars=25, file=None),
    MessageSent(at=1000.0, to="counterpart", chars=12, file=None),
  ])
  assert_eq(fixture.luna().view().messages_sent, 2)
}

///|
async test "send has no other recipient than the counterpart" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  let (text, is_error) = output(
    call(luna, "send", { "to": "session-7", "text": "Hi." }),
  )
  assert_true(is_error)
  assert_true(text.contains("There is no directory of other sessions yet"))
  assert_eq(@luna_tool.read_journal(fixture.dir + "/luna.jsonl"), [])
}

///|
async test "a session that left sends nothing" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  ignore(call(luna, "leave", { "resumable": true }))
  let (text, is_error) = output(call(luna, "send", { "text": "Hi." }))
  assert_true(is_error)
  assert_true(text.contains("You have left"))
  assert_eq(sent_events(@luna_tool.read_journal(fixture.dir + "/luna.jsonl")), [])
}

///|
async test "a long message is written whole to a file and travels as its path" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  let line = "A line of the long message, said once and then again.\n"
  let long = line.repeat(200)
  let action = call(luna, "send", { "text": long, "summary": "The whole log." })
  guard action is Respond(result) else { fail("expected a response") }
  assert_false(result.is_error)
  let path = fixture.dir + "/messages/sent-1.md"
  assert_eq(@fs.read_text(path), long)
  guard @luna_tool.sent_message(result.content) is Some(shown) else {
    fail("expected the message as the person sees it")
  }
  assert_true(shown.has_prefix("The whole log.\n\n"))
  assert_true(shown.contains("`\{path}`"))
  assert_true(result.content.has_prefix("Sent to the person you work with."))
  // With no summary, the person sees its opening lines, cut and marked.
  let action = call(luna, "send", { "text": long })
  guard action is Respond(result) else { fail("expected a response") }
  guard @luna_tool.sent_message(result.content) is Some(shown) else {
    fail("expected the message as the person sees it")
  }
  assert_true(shown.has_prefix(line))
  assert_true(shown.contains("\n…\n\n"))
  assert_true(shown.length() < 1500)
  assert_eq(
    sent_events(@luna_tool.read_journal(fixture.dir + "/luna.jsonl")).map(event => {
      guard event is MessageSent(file~, chars~, ..) else { (None, 0) }
      (file, chars)
    }),
    [
      (Some(path), long.length()),
      (Some(fixture.dir + "/messages/sent-2.md"), long.length()),
    ],
  )
}

///|
async test "a scheduled turn sends at most its limit, and the next one starts afresh" {
  let bed = Clockwork::new()
  defer @fs.remove(bed.dir, recursive=true)
  let luna = bed.luna()
  ignore(luna.sync_scheduled_turns(true))
  let start = luna.begin_scheduled_turn(offer=true, open_tasks=[])
  assert_true(start.input.contains("at most 3 messages in this turn"))
  for i in 0..<3 {
    let (_, is_error) = output(call(luna, "send", { "text": "Thought \{i}." }))
    assert_false(is_error)
  }
  let (text, is_error) = output(call(luna, "send", { "text": "One more." }))
  assert_true(is_error)
  assert_true(text.contains("You have sent 3 messages in this scheduled turn"))
  assert_eq(luna.view().sent_in_scheduled_turn, 3)
  // The count survives a restart of the engine mid-turn.
  assert_eq(bed.luna().view().sent_in_scheduled_turn, 3)
  luna.end_scheduled_turn(interrupted=false)
  // An ordinary turn has no such limit.
  let (_, is_error) = output(call(luna, "send", { "text": "In a reply turn." }))
  assert_false(is_error)
  assert_eq(luna.view().sent_in_scheduled_turn, 3)
  ignore(luna.begin_scheduled_turn(offer=false, open_tasks=[]))
  assert_eq(luna.view().sent_in_scheduled_turn, 0)
  let (_, is_error) = output(call(luna, "send", { "text": "Next time." }))
  assert_false(is_error)
  assert_eq(
    sent_events(@luna_tool.read_journal(bed.dir + "/luna.jsonl")).length(),
    5,
  )
}
