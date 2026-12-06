///|
fn stamped_texts(session : @agent_session.Session) -> Array[String] {
  // Skip the system prompt.
  session.chat_messages()[1:].map(message => message.content.text())
}

///|
test "a person's message reads when it was sent and how long since the last" {
  let base = 1_765_000_000_000L
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system")
    .append(User(UserMessage(Content([Text("hello")]))), unix_ms=base)
    .append(
      User(UserMessage(Content([Text("back again")]))),
      unix_ms=base + 3L * 3_600_000L + 12L * 60_000L,
    )
  let texts = stamped_texts(session)
  assert_eq(texts.length(), 2)
  assert_true(texts[0].has_prefix("[sent "))
  assert_true(texts[0].has_suffix("]\nhello"))
  assert_false(texts[0].contains("after"))
  assert_true(
    texts[1].contains(
      " · 3 h 12 min after your counterpart's previous message]\nback again",
    ),
  )
  // The stamp comes from the stored time: projecting again gives the same
  // bytes, so a cached prefix stays valid.
  assert_eq(stamped_texts(session), texts)
  // A message added during a turn reads as the whole log would project it.
  assert_eq(
    session
    .last_user_model_parts()
    .map(parts => {
      parts.map(part => {
        match part {
          Text(text) => text
          _ => ""
        }
      })
    }),
    Some([texts[1]]),
  )
}

///|
test "a scheduled turn's input is not stamped and is not the person's last word" {
  let base = 1_765_000_000_000L
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system")
    .append(User(UserMessage(Content([Text("hello")]))), unix_ms=base)
    .append(
      User(
        UserMessage(
          Content([Text(@protocol.scheduled_turn_input("your own time"))]),
        ),
      ),
      unix_ms=base + 60L * 60_000L,
    )
    .append(
      User(UserMessage(Content([Text("hi")]))),
      unix_ms=base + 90L * 60_000L,
    )
  let texts = stamped_texts(session)
  assert_true(texts[1].has_prefix(@protocol.ScheduledTurnMarker))
  assert_true(
    texts[2].contains(" · 90 min after your counterpart's previous message]"),
  )
}

///|
test "a message stored without a time, or while muted, carries no stamp" {
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system").append(
    User(UserMessage(Content([Text("no clock")]))),
  )
  assert_eq(stamped_texts(session), ["no clock"])
  assert_eq(@agent_session.sent_stamp(0L, previous=None), None)
}

///|
test "an interrupt keeps its notice under the stamp" {
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system").append(
    User(UserMessage(Content([Text("stop")]), delivery=Interrupt)),
    unix_ms=1_765_000_000_000L,
  )
  let text = stamped_texts(session)[0]
  assert_true(text.has_prefix("[sent "))
  assert_true(
    text.has_suffix("]\n" + @agent_session.InterruptNotice + "\nstop"),
  )
}
