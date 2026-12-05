///|
fn model_texts(session : @agent_session.Session) -> Array[String] {
  // Skip the system prompt.
  session.chat_messages()[1:].map(message => message.content.text())
}

///|
test "an envelope projects its description, never the text" {
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system").append(
    User(
      UserMessage(
        Content([Text("the secret wording")]),
        delivery=Envelope(
          id="m1",
          description="a message of one sentence",
          held=false,
        ),
      ),
    ),
  )
  let texts = model_texts(session)
  assert_eq(texts.length(), 1)
  assert_true(texts[0].contains("[envelope m1]"))
  assert_true(texts[0].contains("a message of one sentence"))
  assert_false(texts[0].contains("secret"))
}

///|
test "a held envelope projects as nothing" {
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system").append(
    User(
      UserMessage(
        Content([Text("held")]),
        delivery=Envelope(id="m1", description="d", held=true),
      ),
    ),
  )
  assert_eq(model_texts(session), [])
}

///|
test "an interrupt shows the text after the stop notice" {
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system").append(
    User(UserMessage(Content([Text("stop, wrong branch")]), delivery=Interrupt)),
  )
  let messages = session.chat_messages()
  assert_eq(messages.length(), 2)
  assert_eq(
    messages[1].content.text(),
    @agent_session.InterruptNotice + "\nstop, wrong branch",
  )
}

///|
test "a delivery round-trips through JSON and is omitted for direct input" {
  let direct = ToJson::to_json(
    @agent_session.UserMessage(Content([Text("hi")])),
  )
  assert_eq(direct.stringify(), "{\"content\":\"hi\"}")
  let enveloped = @agent_session.UserMessage(
    Content([Text("hi")]),
    delivery=Envelope(id="m1", description="d", held=false),
  )
  let json = ToJson::to_json(enveloped)
  let back : @agent_session.UserMessage = @json.from_json(json)
  assert_eq(back, enveloped)
}
