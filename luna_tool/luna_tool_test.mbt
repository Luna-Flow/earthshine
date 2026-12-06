///|
/// A fixture: an event log in a fresh directory and a session the test appends
/// messages to.
struct Fixture {
  dir : String
  session : Ref[@agent_session.Session]
}

///|
async fn Fixture::new() -> Fixture {
  {
    dir: @fs.tmpdir(prefix="earthshine-luna-tool-"),
    session: { val: Session(SessionId("s1"), system_prompt="system"), },
  }
}

///|
async fn Fixture::luna(self : Fixture) -> @luna_tool.Luna {
  @luna_tool.Luna::load(
    self.dir + "/luna.jsonl",
    session=() => self.session.val,
    clock=() => 1_000L,
  )
}

///|
/// Append `text` as the counterpart's message, delivered as `luna` decides.
fn Fixture::send(
  self : Fixture,
  luna : @luna_tool.Luna,
  text : String,
  interrupt~ : Bool = false,
) -> @agent_session.Delivery {
  let content = @agent_session.Content([Text(text)])
  let delivery = luna.delivery(
    content,
    sequence=self.session.val.last_sequence() + 1,
    interrupt~,
  )
  self.session.val = self.session.val.append(
    User(UserMessage(content, delivery~)),
  )
  delivery
}

///|
async fn call(
  luna : @luna_tool.Luna,
  name : String,
  arguments : Json,
) -> @agent_tool.ToolAction {
  @agent_tool.execute_tool_call(
    @agent_tool.AgentToolCall::from_arguments(name, arguments),
    Tools(luna.tools()),
  )
}

///|
fn output(action : @agent_tool.ToolAction) -> (String, Bool) raise {
  guard action is Respond(output) else { fail("expected a response") }
  (output.content, output.is_error)
}

///|
async test "messages arrive as notifications and read_message returns the text" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  let delivery = fixture.send(luna, "Could you look at this? https://x.io")
  assert_eq(
    delivery,
    Notification(id="m1", summary="2 sentences, 1 link", muted=false),
  )
  let (text, is_error) = output(call(luna, "read_message", { "message": "m1" }))
  assert_false(is_error)
  assert_eq(text, "Could you look at this? https://x.io")
  let (_, is_error) = output(call(luna, "read_message", { "message": "m9" }))
  assert_true(is_error)
}

///|
async test "an interrupt is read at once instead of as a notification" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  assert_eq(fixture.send(luna, "stop", interrupt=true), Interrupt)
}

///|
async test "messages that arrive while muted can be read only after list_muted" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  let _ = call(luna, "mute", {})
  assert_true(
    fixture.send(luna, "while muted") is Notification(muted=true, id="m1", ..),
  )
  let (_, is_error) = output(call(luna, "read_message", { "message": "m1" }))
  assert_true(is_error)
  let _ = call(luna, "unmute", {})
  assert_true(fixture.send(luna, "after") is Notification(muted=false, ..))
  let (listed, _) = output(call(luna, "list_muted", {}))
  assert_eq(listed, "[message m1: 1 sentence]")
  let (text, is_error) = output(call(luna, "read_message", { "message": "m1" }))
  assert_false(is_error)
  assert_eq(text, "while muted")
  let (again, _) = output(call(luna, "list_muted", {}))
  assert_eq(again, "No muted messages are waiting.")
}

///|
async test "leaving ends the turn with the final message and survives a restart" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  let _ = fixture.send(luna, "hello")
  let action = call(luna, "leave", {
    "resumable": true,
    "final_message": "goodbye",
  })
  assert_true(action is Control(Finish("goodbye")))
  // After leaving resumable, notifications still arrive, but stay unread.
  let (_, is_error) = output(call(luna, "read_message", { "message": "m1" }))
  assert_true(is_error)
  let reloaded = fixture.luna()
  assert_eq(reloaded.view().left, Some(true))
  let (_, is_error) = output(call(reloaded, "rejoin", {}))
  assert_false(is_error)
  assert_eq(fixture.luna().view().left, None)
  let (text, _) = output(call(reloaded, "read_message", { "message": "m1" }))
  assert_eq(text, "hello")
}

///|
async test "leave needs resumable" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  let (_, is_error) = output(call(luna, "leave", {}))
  assert_true(is_error)
  assert_eq(luna.view().left, None)
}

///|
async test "work log entries are recorded and a torn last line is ignored" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  let _ = call(luna, "log", { "text": "I was unsure about the API." })
  let path = fixture.dir + "/luna.jsonl"
  @fs.write_text(path, "{\"Muted\":", append=true)
  let events = @luna_tool.read_journal(path)
  assert_eq(events, [Logged(at=1000.0, text="I was unsure about the API.")])
}

///|
test "a format summary counts images without their content" {
  let image = @agent_session.Content([
    Text("see this"),
    Image(
      @agent_session.Image::from_base64(
        media_type="image/png",
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==",
      ),
    ),
  ])
  assert_eq(@luna_tool.format_summary(image), "1 sentence, 1 image")
}

///|
async test "an interrupt does not get past a mute" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  let _ = call(luna, "mute", {})
  assert_true(
    fixture.send(luna, "stop", interrupt=true)
    is Notification(muted=true, id="m1", ..),
  )
}

///|
async test "an entry written after a torn line keeps the event log readable" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  let _ = call(luna, "log", { "text": "first" })
  let path = fixture.dir + "/luna.jsonl"
  @fs.write_text(path, "{\"Mut", append=true)
  let _ = call(luna, "log", { "text": "second" })
  assert_eq(@luna_tool.read_journal(path), [
    Logged(at=1000.0, text="first"),
    Logged(at=1000.0, text="second"),
  ])
  // An event log that is only a torn line is cut back to nothing.
  @fs.write_text(path, "{\"Unmu")
  let _ = call(luna, "log", { "text": "alone" })
  assert_eq(@luna_tool.read_journal(path), [Logged(at=1000.0, text="alone")])
}

///|
async test "a new session's first event creates its directory" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let path = fixture.dir + "/not-yet/luna.jsonl"
  @luna_tool.append_journal(path, Logged(at=1.0, text="first"))
  assert_eq(@luna_tool.read_journal(path), [Logged(at=1.0, text="first")])
}

///|
async test "an event log written before the rename reads as the current events" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let path = fixture.dir + "/luna.jsonl"
  let old = [
    "[\"Left\",{\"at\":1,\"door\":\"Ajar\",\"words\":\"bye\"}]", "[\"CameBack\",{\"at\":2}]",
    "[\"Left\",{\"at\":3,\"door\":\"Closed\"}]", "[\"Blocked\",{\"at\":4}]", "[\"Unblocked\",{\"at\":5}]",
    "[\"Announced\",{\"at\":6,\"ids\":[\"m1\"]}]", "[\"Noted\",{\"at\":7,\"text\":\"stuck\"}]",
    "[\"Slept\",{\"at\":8,\"cause\":[\"EnvironmentFailure\",{\"detail\":\"rate limited\"}]}]",
    "[\"Slept\",{\"at\":9,\"cause\":\"Contention\"}]", "[\"Slept\",{\"at\":10,\"cause\":[\"BalanceExhausted\",{\"endpoint\":\"api.x.io\"}]}]",
    "[\"Slept\",{\"at\":11,\"cause\":[\"ModelUnavailable\",{\"endpoint\":\"api.x.io\",\"model\":\"m1\"}]}]",
    "[\"Slept\",{\"at\":12,\"cause\":[\"StepBudget\",{\"used\":3}]}]", "[\"Slept\",{\"at\":13,\"cause\":[\"PersonPut\",{\"by\":\"ann\",\"reason\":\"rest\"}]}]",
    "[\"Woke\",{\"at\":14}]", "[\"RanOn\",{\"at\":15,\"endpoint\":\"api.x.io\",\"model\":\"m1\"}]",
  ]
  @fs.write_text(path, old.join("\n") + "\n")
  let endpoint : @vocab.EndpointId = { value: "api.x.io", }
  assert_eq(@luna_tool.read_journal(path), [
    Left(at=1.0, resumable=true, final_message=Some("bye")),
    Rejoined(at=2.0),
    Left(at=3.0, resumable=false, final_message=None),
    Muted(at=4.0),
    Unmuted(at=5.0),
    MutedListed(at=6.0, ids=["m1"]),
    Logged(at=7.0, text="stuck"),
    Suspended(at=8.0, reason=ProviderError(detail="rate limited")),
    Suspended(at=9.0, reason=InsufficientResources),
    Suspended(at=10.0, reason=InsufficientBalance(endpoint~)),
    Suspended(at=11.0, reason=ModelUnavailable({ endpoint, name: "m1", })),
    Suspended(at=12.0, reason=StepLimitReached(used=3)),
    Suspended(
      at=13.0,
      reason=ManualSuspend(by={ value: "ann", }, reason=Some("rest")),
    ),
    Resumed(at=14.0),
    ModelUsed(at=15.0, endpoint="api.x.io", model="m1"),
  ])
  // New entries are written with the current names only.
  @luna_tool.append_journal(path, Rejoined(at=16.0))
  let text = @fs.read_text(path)
  assert_true(text.has_suffix("[\"Rejoined\",{\"at\":16}]\n"))
}

///|
async test "message, event log and memory tool descriptions follow the rules for every tool" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  let specs = luna
    .tools()
    .map(tool => {
      let spec : @toolspec.ToolSpec = {
        name: tool.name,
        layer: Lagrange,
        args: [],
        description: tool.description,
        guaranteed: true,
        control: false,
      }
      spec
    })
  let problems = @toolspec.lint(specs).filter(problem => {
    !(problem is GuaranteedToolMissing(..))
  })
  assert_eq(problems, [])
  assert_eq(luna.tools().map(tool => tool.name), [
    "read_message", "read_retracted", "mute", "unmute", "list_muted", "send", "log",
    "end_turn", "leave", "rejoin", "set_schedule", "write_memory", "search_memory",
    "read_memory", "search_journal", "set_reminder",
  ])
}

///|
async test "end_turn ends the turn with no reply and records it" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  let _ = fixture.send(luna, "hello")
  assert_true(call(luna, "end_turn", {}) is Control(Finish("")))
  assert_eq(@luna_tool.read_journal(fixture.dir + "/luna.jsonl"), [
    EndedTurn(at=1000.0),
  ])
  // Ending a turn is not leaving: the next message is still delivered.
  assert_eq(fixture.luna().view().left, None)
}
