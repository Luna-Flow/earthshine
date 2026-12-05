///|
/// A session, a journal in a fresh directory and a clock the test moves.
struct Bed {
  dir : String
  session : Ref[@agent_session.Session]
  now : Ref[Int64]
}

///|
async fn Bed::new() -> Bed {
  {
    dir: @fs.tmpdir(prefix="earthshine-luna-sleep-"),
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
test "environment failures end a turn as a failure that sleeps" {
  let ending = (terminal : @agent_session.TurnTerminal?, error : Error?) => {
    @luna_tool.turn_ending(terminal, error~, steps=3, endpoint="api.x.io")
  }
  let failed : @agent_session.TurnTerminal? = Some(Failed("agent failed"))
  assert_eq(ending(failed, Some(rate_limited())), Failed(RateLimited))
  assert_eq(
    ending(failed, Some(@client.HttpError(status=402, body="", detail=""))),
    Failed(PaymentRequired({ value: "api.x.io", })),
  )
  assert_eq(
    ending(failed, Some(@client.HttpError(status=503, body="", detail=""))),
    Failed(Network("the provider answered HTTP 503")),
  )
  assert_eq(
    ending(failed, Some(Failure("stream dropped\nattempts: 5/5"))),
    Failed(Network("stream dropped")),
  )
  assert_eq(ending(Some(MaxStepsExhausted), None), Failed(StepCeiling(3)))
  assert_eq(
    ending(Some(Failed("agent setup failed: no tools")), None),
    Failed(Network("agent setup failed: no tools")),
  )
}

///|
test "a finished turn, an abort and a cancel do not sleep" {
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
async test "a rate limit puts the session to sleep and the next turn wakes it" {
  let life = Bed::new()
  defer @fs.remove(life.dir, recursive=true)
  let luna = life.luna()
  assert_eq(
    luna.begin_turn(
      model="deepseek-v4-pro",
      endpoint="https://api.deepseek.com/chat/completions",
    ),
    [],
  )
  life.turn(1, Failed("agent failed: 429"))
  let cause = luna.turn_ended(error=Some(rate_limited()))
  assert_eq(
    cause,
    Some(EnvironmentFailure(detail="rate limited (429) after retries")),
  )
  json_inspect(luna.view().life(), content={
    "state": "asleep",
    "since_ms": 1000,
    "cause": "rate limited (429) after retries",
  })
  // The sleep survives the process: a reloaded journal is still asleep.
  assert_eq(life.luna().view().life().state, "asleep")
  life.now.val = 1_000L + 65_000L
  let notices = luna.begin_turn(
    model="deepseek-v4-pro",
    endpoint="https://api.deepseek.com/chat/completions",
  )
  assert_eq(notices.length(), 1)
  assert_true(notices[0].contains("You slept from 1970-01-01 00:00 UTC"))
  assert_true(notices[0].contains("rate limited (429) after retries"))
  assert_true(notices[0].contains("Nothing of your work was lost."))
  assert_eq(luna.view().life().state, "awake")
  assert_eq(life.luna().view().life().state, "awake")
  // Waking happens once: the turn after it starts plainly.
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
  let life = Bed::new()
  defer @fs.remove(life.dir, recursive=true)
  let luna = life.luna()
  life.turn(2, Finished("done"))
  assert_eq(luna.turn_ended(error=None), None)
  assert_eq(@luna_tool.read_journal(life.dir + "/luna.jsonl"), [])
}

///|
async test "the step budget sleeps with the steps taken and wakes with a budget" {
  let life = Bed::new()
  defer @fs.remove(life.dir, recursive=true)
  let luna = life.luna()
  life.turn(1, Finished("earlier"))
  life.turn(4, MaxStepsExhausted)
  assert_eq(luna.turn_ended(error=None), Some(StepBudget(used=4)))
  assert_eq(luna.view().life().cause, Some("step budget reached after 4 steps"))
  let notices = luna.begin_turn(model="m", endpoint="x.io", budget=4)
  assert_true(notices[0].contains("You reached your step budget after 4 steps"))
  assert_true(notices[0].contains("you now have 4 more"))
}

///|
async test "a turn on another model is told which model it ran on before" {
  let life = Bed::new()
  defer @fs.remove(life.dir, recursive=true)
  let luna = life.luna()
  assert_eq(luna.begin_turn(model="a", endpoint="https://one.io/v1"), [])
  assert_eq(life.luna().begin_turn(model="a", endpoint="https://one.io/v1"), [])
  let notices = life.luna().begin_turn(model="b", endpoint="https://two.io/v1")
  assert_eq(notices, [
    "Your last turn ran on a (one.io). This one runs on b (two.io). Your memory, relationships and intentions are all here.",
  ])
  let journal = @luna_tool.read_journal(life.dir + "/luna.jsonl")
  assert_eq(journal, [
    RanOn(at=1_000.0, endpoint="one.io", model="a"),
    RanOn(at=1_000.0, endpoint="two.io", model="b"),
  ])
}

///|
test "life is shown as clients read it" {
  let view = @luna_tool.View::new()
  json_inspect(view.life(), content={
    "state": "awake",
    "since_ms": null,
    "cause": null,
  })
  let asleep = view.apply(
    Slept(at=5.0, cause=BalanceExhausted(endpoint="api.x.io")),
  )
  json_inspect(asleep.life(), content={
    "state": "asleep",
    "since_ms": 5,
    "cause": "balance exhausted on api.x.io",
  })
  // A session that left is shown as left, whatever else holds.
  json_inspect(asleep.apply(Left(at=6.0, door=Closed, words=None)).life(), content={
    "state": "left_closed",
    "since_ms": null,
    "cause": null,
  })
}
