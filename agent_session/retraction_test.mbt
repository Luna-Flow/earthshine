///|
fn retraction_texts(session : @agent_session.Session) -> Array[String] {
  // Skip the system prompt.
  session.chat_messages()[1:].map(message => message.content.text())
}

///|
fn refused(build : () -> @agent_session.SessionItem raise) -> Bool {
  ignore(build()) catch {
    _ => return true
  }
  false
}

///|
fn retraction_fixture() -> @agent_session.Session {
  @agent_session.Session(SessionId("s1"), system_prompt="system")
  .append(User(UserMessage(Content([Text("first")]))))
  .append(Terminal(Finished("answer one")))
  .append(User(UserMessage(Content([Text("second")]))))
  .append(Assistant(AssistantMessage("answer two", tool_calls=[])))
  .append(Terminal(Finished("answer two")))
}

///|
test "a retraction folds the message and everything after it into one line" {
  let session = retraction_fixture()
  let retraction = session.retraction_item(from_sequence=3)
  assert_true(
    retraction is Retraction(record) &&
    record.from_sequence() == 3 &&
    record.to_sequence() == 5,
  )
  let retracted = session.append(retraction)
  let texts = retraction_texts(retracted)
  assert_eq(texts.length(), 3)
  assert_eq(texts[0], "first")
  assert_eq(texts[1], "answer one")
  assert_true(texts[2].has_prefix("[retracted events 3..5:"))
  assert_false(texts.any(text => text.contains("second")))
  assert_true(retracted.is_retracted(3))
  assert_true(retracted.is_retracted(5))
  assert_false(retracted.is_retracted(2))
  // The latest turn left standing is the one before the retracted part.
  assert_eq(retracted.last_terminal(), Some(Finished("answer one")))
}

///|
test "a message sent after a retraction follows its line" {
  let session = retraction_fixture()
  let session = session
    .append(session.retraction_item(from_sequence=3))
    .append(User(UserMessage(Content([Text("second, edited")]))))
  let texts = retraction_texts(session)
  assert_eq(texts.length(), 4)
  assert_true(texts[2].has_prefix("[retracted events 3..5:"))
  assert_eq(texts[3], "second, edited")
  // A later retraction may take back the earlier one with its range.
  let again = session.append(session.retraction_item(from_sequence=1))
  let texts = retraction_texts(again)
  assert_eq(texts.length(), 1)
  assert_true(texts[0].has_prefix("[retracted events 1..7:"))
}

///|
test "only a standing message the person sent can be retracted" {
  let session = retraction_fixture()
  // Not a message.
  assert_true(refused(() => session.retraction_item(from_sequence=2)))
  // No such event.
  assert_true(refused(() => session.retraction_item(from_sequence=9)))
  let retracted = session.append(session.retraction_item(from_sequence=3))
  // Already retracted.
  assert_true(refused(() => retracted.retraction_item(from_sequence=3)))
  // A summary's text was written from the events it covers.
  let compacted = session.compact(
    content="what happened",
    from_sequence=1,
    to_sequence=5,
  )
  assert_true(refused(() => compacted.retraction_item(from_sequence=3)))
  // A scheduled turn's input is the session's own time, not the person's.
  let scheduled = session.append(
    User(
      UserMessage(
        Content([Text(@protocol.scheduled_turn_input("your own time"))]),
      ),
    ),
  )
  assert_true(refused(() => scheduled.retraction_item(from_sequence=6)))
}

///|
test "a retraction round-trips through its stored form" {
  let session = retraction_fixture()
  let session = session.append(session.retraction_item(from_sequence=3))
  let json = ToJson::to_json(session)
  guard json is { "events": Array(events), .. } else { fail("no events") }
  let expected : Json = {
    "kind": "retraction",
    "payload": { "from_sequence": 3, "to_sequence": 5 },
  }
  assert_true(events[5] is { "item": item, .. } && item == expected)
  let decoded : @agent_session.Session = @json.from_json(json)
  assert_eq(retraction_texts(decoded), retraction_texts(session))
}
