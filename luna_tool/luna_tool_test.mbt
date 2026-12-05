///|
/// A fixture: a journal in a fresh directory and a session the test appends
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
  urgent~ : Bool = false,
) -> @agent_session.Delivery {
  let content = @agent_session.Content([Text(text)])
  let delivery = luna.delivery(
    content,
    sequence=self.session.val.last_sequence() + 1,
    urgent~,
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
async test "messages arrive as envelopes and open returns the text" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  let delivery = fixture.send(luna, "Could you look at this? https://x.io")
  assert_eq(
    delivery,
    Envelope(id="m1", description="2 sentences, 1 link", held=false),
  )
  let (text, is_error) = output(call(luna, "open", { "envelope": "m1" }))
  assert_false(is_error)
  assert_eq(text, "Could you look at this? https://x.io")
  let (_, is_error) = output(call(luna, "open", { "envelope": "m9" }))
  assert_true(is_error)
}

///|
async test "send now interrupts instead of sealing an envelope" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  assert_eq(fixture.send(luna, "stop", urgent=true), Interrupt)
}

///|
async test "messages held while blocking open only after announce_held" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  let _ = call(luna, "block", {})
  assert_true(
    fixture.send(luna, "while blocked") is Envelope(held=true, id="m1", ..),
  )
  let (_, is_error) = output(call(luna, "open", { "envelope": "m1" }))
  assert_true(is_error)
  let _ = call(luna, "unblock", {})
  assert_true(fixture.send(luna, "after") is Envelope(held=false, ..))
  let (listed, _) = output(call(luna, "announce_held", {}))
  assert_true(listed.contains("[envelope m1]"))
  assert_false(listed.contains("[envelope m2]"))
  let (text, is_error) = output(call(luna, "open", { "envelope": "m1" }))
  assert_false(is_error)
  assert_eq(text, "while blocked")
  let (again, _) = output(call(luna, "announce_held", {}))
  assert_eq(again, "No messages are held.")
}

///|
async test "leaving ends the turn with the words and survives a restart" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  let _ = fixture.send(luna, "hello")
  let action = call(luna, "leave", { "door": "ajar", "words": "goodbye" })
  assert_true(action is Control(Finish("goodbye")))
  // Behind an ajar door envelopes still arrive, but stay closed.
  let (_, is_error) = output(call(luna, "open", { "envelope": "m1" }))
  assert_true(is_error)
  let reloaded = fixture.luna()
  assert_eq(reloaded.view().presence(), Left(Ajar))
  let (_, is_error) = output(call(reloaded, "come_back", {}))
  assert_false(is_error)
  assert_eq(fixture.luna().view().presence(), Present)
  let (text, _) = output(call(reloaded, "open", { "envelope": "m1" }))
  assert_eq(text, "hello")
}

///|
async test "leave needs a door" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  let (_, is_error) = output(call(luna, "leave", {}))
  assert_true(is_error)
  assert_eq(luna.view().presence(), Present)
}

///|
async test "notes are journaled and a torn last line is ignored" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  let _ = call(luna, "note", { "text": "I was unsure about the API." })
  let path = fixture.dir + "/luna.jsonl"
  @fs.write_text(path, "{\"Blocked\":", append=true)
  let events = @luna_tool.read_journal(path)
  assert_eq(events, [Noted(at=1000.0, text="I was unsure about the API.")])
}

///|
test "an envelope describes images without their content" {
  let image = @agent_session.Content([
    Text("see this"),
    Image(
      @agent_session.Image::from_base64(
        media_type="image/png",
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==",
      ),
    ),
  ])
  assert_eq(@luna_tool.describe(image), "1 sentence, 1 image")
}

///|
async test "send now does not get past a block" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  let _ = call(luna, "block", {})
  assert_true(
    fixture.send(luna, "stop", urgent=true) is Envelope(held=true, id="m1", ..),
  )
}

///|
async test "an entry written after a torn line keeps the journal readable" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let luna = fixture.luna()
  let _ = call(luna, "note", { "text": "first" })
  let path = fixture.dir + "/luna.jsonl"
  @fs.write_text(path, "{\"Blo", append=true)
  let _ = call(luna, "note", { "text": "second" })
  assert_eq(@luna_tool.read_journal(path), [
    Noted(at=1000.0, text="first"),
    Noted(at=1000.0, text="second"),
  ])
  // A journal that is only a torn line is cut back to nothing.
  @fs.write_text(path, "{\"Unbl")
  let _ = call(luna, "note", { "text": "alone" })
  assert_eq(@luna_tool.read_journal(path), [Noted(at=1000.0, text="alone")])
}

///|
async test "a new session's first event creates its directory" {
  let fixture = Fixture::new()
  defer @fs.remove(fixture.dir, recursive=true)
  let path = fixture.dir + "/not-yet/luna.jsonl"
  @luna_tool.append_journal(path, Noted(at=1.0, text="first"))
  assert_eq(@luna_tool.read_journal(path), [Noted(at=1.0, text="first")])
}
