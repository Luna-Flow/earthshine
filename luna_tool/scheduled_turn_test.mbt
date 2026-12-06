///|
/// A session whose events carry the time of a clock the test moves, and an
/// event log in a fresh directory.
struct Clockwork {
  dir : String
  session : Ref[@agent_session.Session]
  now : Ref[Int64]
}

///|
const Hour : Int64 = 3_600_000L

///|
async fn Clockwork::new() -> Clockwork {
  {
    dir: @fs.tmpdir(prefix="earthshine-luna-scheduled-"),
    session: { val: Session(SessionId("s1"), system_prompt="system"), },
    now: { val: 10L * Hour, },
  }
}

///|
async fn Clockwork::luna(self : Clockwork) -> @luna_tool.Luna {
  @luna_tool.Luna::load(
    self.dir + "/luna.jsonl",
    session=() => self.session.val,
    clock=() => self.now.val,
  )
}

///|
fn Clockwork::append(
  self : Clockwork,
  item : @agent_session.SessionItem,
) -> Unit {
  self.session.val = self.session.val.append(item, unix_ms=self.now.val)
}

///|
/// The counterpart's message, as `luna` delivers it, then a finished turn.
fn Clockwork::message(
  self : Clockwork,
  luna : @luna_tool.Luna,
  text : String,
) -> Unit {
  let content = @agent_session.Content([Text(text)])
  let delivery = luna.delivery(
    content,
    sequence=self.session.val.last_sequence() + 1,
    interrupt=false,
  )
  self.append(User(UserMessage(content, submission_id="sub", delivery~)))
  self.append(Terminal(Finished("")))
}

///|
/// A successful `read_message` of `id`, as the session record holds it.
fn Clockwork::read(self : Clockwork, id : String) -> Unit {
  self.append(
    Assistant(
      AssistantMessage("", tool_calls=[
        ToolCall(
          id="call-\{id}",
          name="read_message",
          arguments="{\"message\":\"\{id}\"}",
        ),
      ]),
    ),
  )
  self.append(
    Tool(
      ToolResult(tool_call_id="call-\{id}", tool_name="read_message", content=[
        Text("the text"),
      ]),
    ),
  )
}

///|
async fn schedule(luna : @luna_tool.Luna, arguments : Json) -> (String, Bool) {
  output(
    @agent_tool.execute_tool_call(
      @agent_tool.AgentToolCall::from_arguments("set_schedule", arguments),
      Tools(luna.tools()),
    ),
  )
}

///|
async test "scheduled turns are off until the person gives them" {
  let bed = Clockwork::new()
  defer @fs.remove(bed.dir, recursive=true)
  let luna = bed.luna()
  assert_eq(luna.sync_scheduled_turns(false), None)
  assert_eq(luna.scheduled_turn_decision(), Wait(NotGiven))
  let (text, is_error) = schedule(luna, { "want": true })
  assert_true(is_error)
  assert_true(text.contains("only the person you work with can give them"))
  assert_eq(@luna_tool.read_journal(bed.dir + "/luna.jsonl"), [])
}

///|
async test "the offer turn comes after an hour of quiet, and ending it unanswered is a no" {
  let bed = Clockwork::new()
  defer @fs.remove(bed.dir, recursive=true)
  let luna = bed.luna()
  bed.message(luna, "hello")
  assert_eq(luna.sync_scheduled_turns(true), None)
  assert_eq(
    luna.scheduled_turn_decision(),
    Wait(TooSoon(until={ ms: 11L * Hour, })),
  )
  bed.now.val = 11L * Hour
  assert_eq(luna.scheduled_turn_decision(), Start(offer=true))
  let start = luna.begin_scheduled_turn(offer=true, open_tasks=[])
  assert_true(start.input.has_prefix("[scheduled turn]\n"))
  assert_true(start.input.contains("has given you scheduled turns"))
  assert_true(start.input.contains("Ending it without an answer means no"))
  assert_eq(luna.scheduled_turn_decision(), Wait(OfferRunning))
  luna.end_scheduled_turn(interrupted=false)
  bed.now.val = 30L * Hour
  assert_eq(luna.scheduled_turn_decision(), Wait(Declined))
  // The answer survives a restart, and is followed.
  let reloaded = bed.luna()
  assert_eq(reloaded.sync_scheduled_turns(true), None)
  assert_eq(reloaded.scheduled_turn_decision(), Wait(Declined))
}

///|
async test "an offer turn a message cut short is no answer: the offer stands" {
  let bed = Clockwork::new()
  defer @fs.remove(bed.dir, recursive=true)
  let luna = bed.luna()
  ignore(luna.sync_scheduled_turns(true))
  ignore(luna.begin_scheduled_turn(offer=true, open_tasks=[]))
  luna.end_scheduled_turn(interrupted=true)
  bed.now.val = 20L * Hour
  assert_eq(luna.scheduled_turn_decision(), Start(offer=true))
  // An engine that stopped mid-turn leaves it running in the log; the next
  // engine closes it as cut short.
  ignore(luna.begin_scheduled_turn(offer=true, open_tasks=[]))
  let restarted = bed.luna()
  assert_eq(restarted.scheduled_turn_decision(), Wait(OfferRunning))
  ignore(restarted.sync_scheduled_turns(true))
  assert_eq(restarted.scheduled_turn_decision(), Start(offer=true))
}

///|
async test "the session's schedule is followed within the limits, and it can decline later" {
  let bed = Clockwork::new()
  defer @fs.remove(bed.dir, recursive=true)
  let luna = bed.luna()
  ignore(luna.sync_scheduled_turns(true))
  ignore(luna.begin_scheduled_turn(offer=true, open_tasks=[]))
  let (text, is_error) = schedule(luna, { "want": true, "every_hours": 0.25 })
  assert_false(is_error)
  assert_eq(text, "Your scheduled turns come about every 1 h, at most 4 a day.")
  luna.end_scheduled_turn(interrupted=false)
  bed.append(Terminal(Finished("")))
  assert_eq(
    luna.scheduled_turn_decision(),
    Wait(TooSoon(until={ ms: 11L * Hour, })),
  )
  bed.now.val = 11L * Hour
  assert_eq(luna.scheduled_turn_decision(), Start(offer=false))
  // Four a day at most.
  for _ in 0..<3 {
    ignore(luna.begin_scheduled_turn(offer=false, open_tasks=[]))
    luna.end_scheduled_turn(interrupted=false)
    bed.now.val += Hour
  }
  assert_eq(
    luna.scheduled_turn_decision(),
    Wait(DailyCapReached(until={ ms: 34L * Hour, })),
  )
  let (_, is_error) = schedule(luna, { "want": false })
  assert_false(is_error)
  bed.now.val = 100L * Hour
  assert_eq(luna.scheduled_turn_decision(), Wait(Declined))
  let (_, is_error) = schedule(luna, { "want": "maybe" })
  assert_true(is_error)
}

///|
async test "taking scheduled turns back is told, and a new offer says it was asked before" {
  let bed = Clockwork::new()
  defer @fs.remove(bed.dir, recursive=true)
  let luna = bed.luna()
  ignore(luna.sync_scheduled_turns(true))
  ignore(luna.begin_scheduled_turn(offer=true, open_tasks=[]))
  luna.end_scheduled_turn(interrupted=false)
  let told = luna.sync_scheduled_turns(false)
  assert_true(
    told is Some(text) && text.contains("took your scheduled turns back"),
  )
  assert_eq(luna.scheduled_turn_decision(), Wait(NotGiven))
  assert_eq(luna.sync_scheduled_turns(false), None)
  ignore(luna.sync_scheduled_turns(true))
  bed.now.val = 20L * Hour
  assert_eq(luna.scheduled_turn_decision(), Start(offer=true))
  let start = luna.begin_scheduled_turn(offer=true, open_tasks=[])
  assert_true(start.input.contains("asked once before"))
}

///|
async test "a session that left or is suspended gets no scheduled turn" {
  let bed = Clockwork::new()
  defer @fs.remove(bed.dir, recursive=true)
  let luna = bed.luna()
  ignore(luna.sync_scheduled_turns(true))
  bed.now.val = 20L * Hour
  @luna_tool.append_journal(
    bed.dir + "/luna.jsonl",
    Suspended(at=1.0, reason=InsufficientResources),
  )
  assert_eq(bed.luna().scheduled_turn_decision(), Wait(Suspended))
  let _ = @agent_tool.execute_tool_call(
    @agent_tool.AgentToolCall::from_arguments("leave", { "resumable": true }),
    Tools(luna.tools()),
  )
  assert_eq(luna.scheduled_turn_decision(), Wait(Left))
}

///|
async test "a scheduled turn that uses its steps ends without suspending" {
  let bed = Clockwork::new()
  defer @fs.remove(bed.dir, recursive=true)
  let luna = bed.luna()
  bed.append(User(UserMessage(Content([Text("[scheduled turn]\n...")]))))
  bed.append(Assistant(AssistantMessage("thinking")))
  bed.append(Terminal(MaxStepsExhausted))
  assert_eq(luna.turn_ended(error=None, scheduled=true), None)
  assert_eq(luna.view().status(), Active)
}

///|
async test "the wake names unread messages, muted ones marked, and how long it has been" {
  let bed = Clockwork::new()
  defer @fs.remove(bed.dir, recursive=true)
  let luna = bed.luna()
  ignore(luna.sync_scheduled_turns(true))
  bed.message(luna, "first, which is read")
  bed.read("m1")
  bed.now.val = 11L * Hour
  bed.message(luna, "second")
  let _ = @agent_tool.execute_tool_call(
    @agent_tool.AgentToolCall::from_arguments("mute", {}),
    Tools(luna.tools()),
  )
  bed.message(luna, "third, while muted")
  bed.now.val = 14L * Hour
  let start = luna.begin_scheduled_turn(offer=true, open_tasks=[
    "t1 task [ready] read the paper",
  ])
  assert_true(start.input.contains("It is now "))
  assert_true(start.input.contains("It has been 3 h since your last turn."))
  assert_true(
    start.input.contains(
      "2 messages from the person you work with are waiting, not read yet (1 of them arrived while you muted them",
    ),
  )
  assert_true(start.input.contains("- [message m5: 1 sentence]\n"))
  let summary = @luna_tool.format_summary(Content([Text("third, while muted")]))
  assert_true(start.input.contains("- [message m7: \{summary}] (muted)"))
  assert_false(start.input.contains("[message m1:"))
  assert_true(
    start.input.contains("Your open tasks:\n- t1 task [ready] read the paper"),
  )
  assert_true(start.input.contains("Nothing from your memory was recalled"))
  assert_eq(start.memory, None)
}

///|
async test "with nothing waiting the wake says how long it has been quiet" {
  let bed = Clockwork::new()
  defer @fs.remove(bed.dir, recursive=true)
  let luna = bed.luna()
  ignore(luna.sync_scheduled_turns(true))
  bed.message(luna, "hello")
  bed.read("m1")
  bed.now.val = 15L * Hour
  let start = luna.begin_scheduled_turn(offer=true, open_tasks=[])
  assert_true(
    start.input.contains("No message is waiting, and none has arrived for 5 h."),
  )
}

///|
async test "reminders reach the scheduled turn in a notice only the session sees" {
  let bed = Clockwork::new()
  defer @fs.remove(bed.dir, recursive=true)
  let luna = bed.luna()
  ignore(luna.sync_scheduled_turns(true))
  let _ = @agent_tool.execute_tool_call(
    @agent_tool.AgentToolCall::from_arguments("set_reminder", {
      "text": "look at the proof again",
      "when": "next_message",
    }),
    Tools(luna.tools()),
  )
  let start = luna.begin_scheduled_turn(offer=true, open_tasks=[])
  assert_true(start.input.contains("follow, in a notice only you see"))
  assert_false(start.input.contains("look at the proof again"))
  guard start.memory is Some(notice) else { fail("expected a memory notice") }
  assert_true(notice.has_prefix(@luna_tool.MemoryNoticePrefix))
  assert_true(notice.contains("have not come due yet"))
  assert_true(notice.contains("look at the proof again"))
}

///|
async test "the event log records each scheduled turn" {
  let bed = Clockwork::new()
  defer @fs.remove(bed.dir, recursive=true)
  let luna = bed.luna()
  ignore(luna.sync_scheduled_turns(true))
  ignore(luna.begin_scheduled_turn(offer=true, open_tasks=[]))
  ignore(schedule(luna, { "want": true, "every_hours": 6 }))
  luna.end_scheduled_turn(interrupted=false)
  let at = (10L * Hour).to_double()
  assert_eq(@luna_tool.read_journal(bed.dir + "/luna.jsonl"), [
    ScheduledTurnsOffered(at~),
    ScheduledTurnStarted(at~, offer=true),
    ScheduleSet(at~, every_ms=Some(6.0 * Hour.to_double())),
    ScheduledTurnEnded(at~, interrupted=false),
  ])
}
