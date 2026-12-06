///|
fn window_texts(session : @agent_session.Session) -> Array[String] {
  // Skip the system prompt.
  session.chat_messages()[1:].map(message => message.content.text())
}

///|
fn window_refused(build : () -> @agent_session.SessionItem raise) -> Bool {
  ignore(build()) catch {
    _ => return true
  }
  false
}

///|
fn window_fixture() -> @agent_session.Session {
  @agent_session.Session(SessionId("s1"), system_prompt="system")
  .append(Runtime(RuntimeNotice("\{@agent_session.GoalPrefix}\nship it")))
  .append(User(UserMessage(Content([Text("first")]))))
  .append(Terminal(Finished("answer one")))
  .append(User(UserMessage(Content([Text("second")]))))
  .append(Terminal(Finished("answer two")))
  .append(User(UserMessage(Content([Text("third")]))))
  .append(Terminal(Finished("answer three")))
}

///|
test "turns past a window move leave the context with no line in their place" {
  let session = window_fixture()
  assert_eq(session.window_start(), 1)
  let moved = session.append(session.window_move_item(through=5))
  assert_true(
    moved.events()[moved.events().length() - 1].item() is WindowMove(record) &&
    record.from_sequence() == 1 &&
    record.to_sequence() == 5,
  )
  assert_eq(moved.window_start(), 6)
  // The goal is the present, not the past: its marker stays.
  assert_eq(window_texts(moved), [
    "\{@agent_session.GoalPrefix}\nship it",
    "third",
    "answer three",
  ])
}

///|
test "window moves add up and only ever end a whole turn" {
  let session = window_fixture()
  // Not the end of a turn.
  assert_true(window_refused(() => session.window_move_item(through=4)))
  // No such event.
  assert_true(window_refused(() => session.window_move_item(through=99)))
  let once = session.append(session.window_move_item(through=3))
  assert_eq(window_texts(once)[1:], [
    "second", "answer two", "third", "answer three",
  ])
  // Already out of the context.
  assert_true(window_refused(() => once.window_move_item(through=3)))
  let twice = once.append(once.window_move_item(through=5))
  assert_true(
    twice.events()[twice.events().length() - 1].item() is WindowMove(record) &&
    record.from_sequence() == 4,
  )
  assert_eq(window_texts(twice)[1:], ["third", "answer three"])
}

///|
test "a goal cleared before the window moved stays out" {
  let session = window_fixture().append(
    Runtime(RuntimeNotice(@agent_session.GoalClearedNotice)),
  )
  let moved = session.append(session.window_move_item(through=5))
  assert_eq(window_texts(moved)[0], "third")
}

///|
test "a window move round-trips through its stored form" {
  let session = window_fixture()
  let session = session.append(session.window_move_item(through=3))
  let json = ToJson::to_json(session)
  guard json is { "events": Array(events), .. } else { fail("no events") }
  let expected : Json = {
    "kind": "window_move",
    "payload": { "from_sequence": 1, "to_sequence": 3 },
  }
  assert_true(events[7] is { "item": item, .. } && item == expected)
  let decoded : @agent_session.Session = @json.from_json(json)
  assert_eq(window_texts(decoded), window_texts(session))
  assert_eq(decoded.window_start(), 4)
}
