///|
/// A session, an event log in a fresh directory and a clock the test moves.
struct Bed {
  dir : String
  session : Ref[@agent_session.Session]
  now : Ref[Int64]
}

///|
async fn Bed::new() -> Bed {
  {
    dir: @fs.tmpdir(prefix="earthshine-luna-suspend-"),
    session: { val: Session(SessionId("s1"), system_prompt="system"), },
    now: { val: 1_000L, },
  }
}

///|
async fn Bed::luna(self : Bed) -> @luna_tool.Luna {
  @luna_tool.Luna::load(
    self.dir + "/luna.jsonl",
    session=() => self.session.val,
    clock=() => self.now.val,
  )
}

///|
/// Append one turn: the prompt, `steps` model responses and its terminal.
fn Bed::turn(
  self : Bed,
  steps : Int32,
  terminal : @agent_session.TurnTerminal,
) -> Unit {
  let mut session = self.session.val.append(
    User(UserMessage(Content([Text("go")]))),
  )
  for _ in 0..<steps {
    session = session.append(Assistant(AssistantMessage("working")))
  }
  self.session.val = session.append(Terminal(terminal))
}

///|
fn rate_limited() -> Error {
  @client.HttpError(status=429, body="slow down", detail="429")
}

///|
test "environment failures end a turn as a failure that suspends" {
  let ending = (terminal : @agent_session.TurnTerminal?, error : Error?) => {
    @luna_tool.turn_ending(terminal, error~, steps=3, endpoint="api.x.io")
  }
  let failed : @agent_session.TurnTerminal? = Some(Failed("agent failed"))
  assert_eq(ending(failed, Some(rate_limited())), Failed(RateLimited))
  assert_eq(
    ending(failed, Some(@client.HttpError(status=402, body="", detail=""))),
    Failed(InsufficientBalance({ value: "api.x.io", })),
  )
  assert_eq(
    ending(failed, Some(@client.HttpError(status=503, body="", detail=""))),
    Failed(Network("the provider answered HTTP 503")),
  )
  assert_eq(
    ending(failed, Some(Failure("stream dropped\nattempts: 5/5"))),
    Failed(Network("stream dropped")),
  )
  assert_eq(ending(Some(MaxStepsExhausted), None), Failed(StepLimitReached(3)))
  assert_eq(
    ending(Some(Failed("agent setup failed: no tools")), None),
    Failed(Network("agent setup failed: no tools")),
  )
}

///|
test "a finished turn, an abort and a cancel do not suspend" {
  let ending = (terminal : @agent_session.TurnTerminal?) => {
    @luna_tool.turn_ending(terminal, error=None, steps=1, endpoint="")
  }
  assert_eq(ending(Some(Finished("done"))), Completed)
  assert_eq(ending(Some(ContextYield("later"))), Completed)
  assert_eq(ending(Some(Aborted("mine"))), Aborted(reason=Some("mine")))
  assert_eq(
    ending(Some(Interrupted("cancelled"))),
    Aborted(reason=Some("cancelled")),
  )
}

///|
async test "a rate limit suspends the session and the next turn resumes it" {
  let bed = Bed::new()
  defer @fs.remove(bed.dir, recursive=true)
  let luna = bed.luna()
  assert_eq(
    luna.begin_turn(
      model="deepseek-v4-pro",
      endpoint="https://api.deepseek.com/chat/completions",
    ),
    [],
  )
  bed.turn(1, Failed("agent failed: 429"))
  let cause = luna.turn_ended(error=Some(rate_limited()))
  assert_eq(
    cause,
    Some(ProviderError(detail="rate limited (429) after retries")),
  )
  json_inspect(luna.view().status(), content={
    "status": "suspended",
    "resumable": null,
    "since_ms": 1000,
    "reason": "rate limited (429) after retries",
  })
  // The suspension survives the process: a reloaded event log is still
  // suspended.
  assert_true(bed.luna().view().status() is Suspended(..))
  bed.now.val = 1_000L + 65_000L
  let notices = luna.begin_turn(
    model="deepseek-v4-pro",
    endpoint="https://api.deepseek.com/chat/completions",
  )
  assert_eq(notices.length(), 1)
  assert_true(
    notices[0].contains("You were suspended from 1970-01-01 00:00 UTC"),
  )
  assert_true(notices[0].contains("rate limited (429) after retries"))
  assert_true(notices[0].contains("Nothing of your work was lost."))
  assert_eq(luna.view().status(), Active)
  assert_eq(bed.luna().view().status(), Active)
  // Resuming happens once: the turn after it starts plainly.
  assert_eq(
    luna.begin_turn(
      model="deepseek-v4-pro",
      endpoint="https://api.deepseek.com/chat/completions",
    ),
    [],
  )
}

///|
async test "a finished turn records nothing" {
  let bed = Bed::new()
  defer @fs.remove(bed.dir, recursive=true)
  let luna = bed.luna()
  bed.turn(2, Finished("done"))
  assert_eq(luna.turn_ended(error=None), None)
  assert_eq(@luna_tool.read_journal(bed.dir + "/luna.jsonl"), [])
}

///|
async test "the step limit suspends with the steps taken and resumes with a new limit" {
  let bed = Bed::new()
  defer @fs.remove(bed.dir, recursive=true)
  let luna = bed.luna()
  bed.turn(1, Finished("earlier"))
  bed.turn(4, MaxStepsExhausted)
  assert_eq(luna.turn_ended(error=None), Some(StepLimitReached(used=4)))
  assert_true(
    luna.view().status() is Suspended(reason=StepLimitReached(used=4), ..),
  )
  json_inspect(luna.view().status(), content={
    "status": "suspended",
    "resumable": null,
    "since_ms": 1000,
    "reason": "step limit reached after 4 steps",
  })
  let notices = luna.begin_turn(model="m", endpoint="x.io", step_limit=4)
  assert_true(notices[0].contains("You reached your step limit after 4 steps"))
  assert_true(notices[0].contains("you now have 4 more"))
}

///|
async test "a turn on another model is told which model it ran on before" {
  let bed = Bed::new()
  defer @fs.remove(bed.dir, recursive=true)
  let luna = bed.luna()
  assert_eq(luna.begin_turn(model="a", endpoint="https://one.io/v1"), [])
  assert_eq(bed.luna().begin_turn(model="a", endpoint="https://one.io/v1"), [])
  let notices = bed.luna().begin_turn(model="b", endpoint="https://two.io/v1")
  assert_eq(notices, [
    "Your last turn ran on a (one.io). This one runs on b (two.io). Your memory, messages and reminders are all here.",
  ])
  let journal = @luna_tool.read_journal(bed.dir + "/luna.jsonl")
  assert_eq(journal, [
    ModelUsed(at=1_000.0, endpoint="one.io", model="a"),
    ModelUsed(at=1_000.0, endpoint="two.io", model="b"),
  ])
}

///|
test "the session status is shown as clients read it" {
  let view = @luna_tool.StatusView::new()
  json_inspect(view.status(), content={
    "status": "active",
    "resumable": null,
    "since_ms": null,
    "reason": null,
  })
  let suspended = view.apply(
    Suspended(
      at=5.0,
      reason=InsufficientBalance(endpoint={ value: "api.x.io", }),
    ),
  )
  json_inspect(suspended.status(), content={
    "status": "suspended",
    "resumable": null,
    "since_ms": 5,
    "reason": "insufficient balance on api.x.io",
  })
  // A session that left is shown as left, whatever else holds.
  let left = suspended.apply(Left(at=6.0, resumable=false, final_message=None))
  json_inspect(left.status(), content={
    "status": "left",
    "resumable": false,
    "since_ms": null,
    "reason": null,
  })
  json_inspect(
    view.apply(Left(at=6.0, resumable=true, final_message=None)).status(),
    content={
      "status": "left",
      "resumable": true,
      "since_ms": null,
      "reason": null,
    },
  )
}

///|
async test "a session whose prompt predates the charter is sent it once" {
  let bed = Bed::new()
  defer @fs.remove(bed.dir, recursive=true)
  let charter = "Task outcomes do not change how you are treated."
  let notices = bed
    .luna()
    .begin_turn(model="m", endpoint="https://api.x.io/v1", charter~)
  assert_eq(notices.length(), 1)
  assert_true(notices[0].has_prefix("[charter] Earthshine now has a charter"))
  assert_true(notices[0].contains("<charter>\n\{charter}\n</charter>"))
  // Sent once: neither the next turn nor a restart sends it again.
  let again = bed
    .luna()
    .begin_turn(model="m", endpoint="https://api.x.io/v1", charter~)
  assert_eq(again, [])
  // A changed charter is sent again, as a change.
  let changed = bed
    .luna()
    .begin_turn(
      model="m",
      endpoint="https://api.x.io/v1",
      charter=charter + " Checking the work is not an evaluation of you.",
    )
  assert_eq(changed.length(), 1)
  assert_true(changed[0].contains("Earthshine now has a charter"))
}

///|
async test "a session whose prompt holds the charter is sent nothing" {
  let bed = Bed::new()
  defer @fs.remove(bed.dir, recursive=true)
  let charter = "Task outcomes do not change how you are treated."
  bed.session.val = Session(
    SessionId("s1"),
    system_prompt="intro\n<charter>\n\{charter}\n</charter>",
  )
  assert_eq(
    bed.luna().begin_turn(model="m", endpoint="https://api.x.io/v1", charter~),
    [],
  )
  // A prompt that holds an older charter is told the charter changed.
  let notices = bed
    .luna()
    .begin_turn(
      model="m",
      endpoint="https://api.x.io/v1",
      charter="A newer charter.",
    )
  assert_true(
    notices[0].has_prefix("[charter] The charter of Earthshine has changed"),
  )
}
