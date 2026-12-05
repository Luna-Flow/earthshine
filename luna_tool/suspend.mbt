///|
/// Why the environment put a session to sleep, as the life journal records
/// it. It mirrors `@vocab.SleepCause` with plain strings, so it can be
/// written as JSON.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum SleepCause {
  /// A 429 after retries, a 5xx, a dropped connection, a broken tool setup.
  EnvironmentFailure(detail~ : String)
  /// A 402 on this endpoint.
  BalanceExhausted(endpoint~ : String)
  /// The model was retired or could not be reached.
  ModelUnavailable(endpoint~ : String, model~ : String)
  /// Resources ran short.
  Contention
  /// The step budget ran out after `used` steps.
  StepBudget(used~ : Int32)
  /// A person put the session to sleep.
  PersonPut(by~ : String, reason~ : String?)
}

///|
/// The same cause in the session vocabulary.
pub fn SleepCause::to_vocab(self : SleepCause) -> @vocab.SleepCause {
  match self {
    EnvironmentFailure(detail~) => EnvironmentFailure(detail~)
    BalanceExhausted(endpoint~) =>
      BalanceExhausted(endpoint={ value: endpoint, })
    ModelUnavailable(endpoint~, model~) =>
      ModelUnavailable({ endpoint: { value: endpoint, }, name: model, })
    Contention => Contention
    StepBudget(used~) => StepBudget(used~)
    PersonPut(by~, reason~) => PersonPut(by={ value: by, }, reason~)
  }
}

///|
/// A cause from the session vocabulary, as the journal records it.
pub fn SleepCause::from_vocab(cause : @vocab.SleepCause) -> SleepCause {
  match cause {
    EnvironmentFailure(detail~) => EnvironmentFailure(detail~)
    BalanceExhausted(endpoint~) => BalanceExhausted(endpoint=endpoint.value)
    ModelUnavailable(m) =>
      ModelUnavailable(endpoint=m.endpoint.value, model=m.name)
    Contention => Contention
    StepBudget(used~) => StepBudget(used~)
    PersonPut(by~, reason~) => PersonPut(by=by.value, reason~)
  }
}

///|
/// A short label for clients: why the session sleeps.
pub fn SleepCause::label(self : SleepCause) -> String {
  match self {
    EnvironmentFailure(detail~) => detail
    BalanceExhausted(endpoint~) => "balance exhausted on \{endpoint}"
    ModelUnavailable(endpoint~, model~) =>
      "model \{model} (\{endpoint}) unavailable"
    Contention => "resources ran short"
    StepBudget(used~) => "step budget reached after \{used} steps"
    PersonPut(by~, ..) => "put to sleep by \{by}"
  }
}

///|
/// Where a session stands, as clients show it.
///
/// `state` is `"awake"`, `"asleep"`, `"left_ajar"` or `"left_closed"`; a
/// session that left is shown as left even if it also sleeps. `since_ms`
/// (unix milliseconds) and `cause` (a short label) are set only when asleep.
#derive(Eq, Debug)
pub struct Life {
  state : String
  since_ms : Double?
  cause : String?
}

///|
/// `{state, since_ms, cause}`, with `null` for an absent value.
pub impl ToJson for Life with fn to_json(self) {
  {
    "state": self.state,
    "since_ms": match self.since_ms {
      Some(ms) => Json(ms)
      None => null
    },
    "cause": match self.cause {
      Some(cause) => Json(cause)
      None => null
    },
  }
}

///|
/// The view as clients show it.
pub fn View::life(self : View) -> Life {
  match (self.presence, self.asleep) {
    (Left(Ajar), _) => { state: "left_ajar", since_ms: None, cause: None, }
    (Left(Closed), _) => { state: "left_closed", since_ms: None, cause: None, }
    (Present, Some((at, cause))) =>
      { state: "asleep", since_ms: Some(at), cause: Some(cause.label()), }
    (Present, None) => { state: "awake", since_ms: None, cause: None, }
  }
}

///|
/// Read the journal at `path` and fold it.
pub async fn read_view(path : String) -> View {
  read_journal(path).fold(init=View::new(), (view, e) => view.apply(e))
}

///|
/// How a turn ended, from the terminal it appended and the error it raised
/// (`None` for a turn that returned). Only an environment's doing maps to a
/// failure that sleeps: an error raised out of the turn (a provider status
/// after retries, a dropped stream, a store that refused a write), a failed
/// setup, or an exhausted step budget, counted as the steps the turn took.
/// A finished turn, a context checkpoint, the session's own abort and a
/// person's cancel do not.
pub fn turn_ending(
  terminal : @agent_session.TurnTerminal?,
  error~ : Error?,
  steps~ : Int32,
  endpoint~ : String,
) -> @session.Ending {
  match (error, terminal) {
    (Some(@client.HttpError(status=429, ..)), _) => Failed(RateLimited)
    (Some(@client.HttpError(status=402, ..)), _) =>
      Failed(PaymentRequired({ value: endpoint, }))
    (Some(@client.HttpError(status~, ..)), _) =>
      Failed(Network("the provider answered HTTP \{status}"))
    (Some(Failure(message)), _) => Failed(Network(first_line(message)))
    (Some(error), _) => Failed(Network(first_line("\{error}")))
    (None, Some(MaxStepsExhausted)) => Failed(StepCeiling(steps))
    (None, Some(Failed(message))) => Failed(Network(first_line(message)))
    (None, Some(Interrupted(reason)) | Some(Aborted(reason))) =>
      Aborted(reason=Some(reason))
    (None, Some(Finished(_)) | Some(ContextYield(_)) | None) => Completed
  }
}

///|
fn first_line(text : String) -> String {
  let line = match text.split_once("\n") {
    Some((line, _)) => line.to_owned()
    None => text
  }
  if line.length() > 200 {
    line.unsafe_substring(start=0, end=200) + "..."
  } else {
    line
  }
}

///|
/// The last turn of the live session: its terminal, if it appended one, and
/// how many model responses it took.
fn Luna::last_turn(self : Luna) -> (@agent_session.TurnTerminal?, Int32) {
  let events = (self.session)().events()
  let mut terminal = None
  let mut steps = 0
  for i = events.length() - 1; i >= 0; i = i - 1 {
    match events[i].item() {
      Terminal(t) if terminal is None && steps == 0 => terminal = Some(t)
      Terminal(_) => break
      Assistant(_) => steps += 1
      _ => ()
    }
  }
  (terminal, steps)
}

///|
/// Record how the last turn ended. When the environment ended it, the session
/// falls asleep and the cause is returned; otherwise nothing is recorded.
/// `error` is what the turn raised, `None` when it returned.
pub async fn Luna::turn_ended(self : Luna, error~ : Error?) -> SleepCause? {
  let (terminal, steps) = self.last_turn()
  let endpoint = match self.view.model {
    Some((endpoint, _)) => endpoint
    None => ""
  }
  match @session.map_ending(turn_ending(terminal, error~, steps~, endpoint~)) {
    Sleep(cause) => {
      let cause = SleepCause::from_vocab(cause)
      self.record(Slept(at=self.now(), cause~))
      Some(cause)
    }
    Idle | Stopped(..) | Fault(_) => None
  }
}

///|
/// Begin a turn on `model` at the API url `endpoint`. Returns the runtime
/// notices the turn's context gets first: how long the session slept and why,
/// if it was asleep, and which model it ran on before, if that changed. Both
/// are recorded: `Woke`, and `RanOn` whenever the model differs from the
/// last one recorded. `budget` is the step budget the waking turn has, told
/// to a session that slept at its step budget.
pub async fn Luna::begin_turn(
  self : Luna,
  model~ : String,
  endpoint~ : String,
  budget? : Int32,
) -> Array[String] {
  let notices = []
  let now = self.now()
  if self.view.asleep is Some((since, cause)) {
    let notice = @session.wake_notice(
      cause.to_vocab(),
      { ms: since.to_int64(), },
      { ms: now.to_int64(), },
      @session.SleepRecord::new(),
      budget?,
    )
    notices.push(@session.render_wake(notice))
    self.record(Woke(at=now))
  }
  let endpoint = endpoint_label(endpoint)
  let current : @vocab.Model = { endpoint: { value: endpoint, }, name: model, }
  let previous : @vocab.Model? = match self.view.model {
    Some((endpoint, name)) => Some({ endpoint: { value: endpoint, }, name, })
    None => None
  }
  if @session.model_notice(previous, current) is Some(notice) {
    notices.push(notice)
  }
  if previous != Some(current) {
    self.record(RanOn(at=now, endpoint~, model~))
  }
  notices
}

///|
/// The host of an API url, which names the endpoint.
fn endpoint_label(url : String) -> String {
  let rest = match url.split_once("://") {
    Some((_, rest)) => rest.to_owned()
    None => url
  }
  match rest.split_once("/") {
    Some((host, _)) => host.to_owned()
    None => rest
  }
}
