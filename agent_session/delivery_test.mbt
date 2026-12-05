///|
fn model_texts(session : @agent_session.Session) -> Array[String] {
  // Skip the system prompt.
  session.chat_messages()[1:].map(message => message.content.text())
}

///|
test "a message notification projects its format summary, never the text" {
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system").append(
    User(
      UserMessage(
        Content([Text("the secret wording")]),
        delivery=Notification(id="m1", summary="1 sentence", muted=false),
      ),
    ),
  )
  let texts = model_texts(session)
  assert_eq(texts.length(), 1)
  assert_eq(texts[0], "[message m1: 1 sentence]")
  assert_false(texts[0].contains("secret"))
}

///|
test "a notification that arrived while muted projects as nothing" {
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system").append(
    User(
      UserMessage(
        Content([Text("muted")]),
        delivery=Notification(id="m1", summary="d", muted=true),
      ),
    ),
  )
  assert_eq(model_texts(session), [])
}

///|
test "an interrupt shows the text after the interrupt notice" {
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
  let notified = @agent_session.UserMessage(
    Content([Text("hi")]),
    delivery=Notification(id="m1", summary="d", muted=false),
  )
  let json = ToJson::to_json(notified)
  let back : @agent_session.UserMessage = @json.from_json(json)
  assert_eq(back, notified)
}

///|
test "a delivery written before the rename still reads" {
  let old : @agent_session.UserMessage = @json.from_json(
    @json.parse(
      "{\"content\":\"hi\",\"delivery\":[\"Envelope\",{\"id\":\"m1\",\"description\":\"1 sentence\",\"held\":true}]}",
    ),
  )
  assert_eq(
    old.delivery(),
    Some(Notification(id="m1", summary="1 sentence", muted=true)),
  )
  let interrupt : @agent_session.UserMessage = @json.from_json(
    @json.parse("{\"content\":\"hi\",\"delivery\":\"Interrupt\"}"),
  )
  assert_eq(interrupt.delivery(), Some(Interrupt))
}
