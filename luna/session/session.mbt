///|
/// Whether a left session keeps a door open for its counterpart's envelopes.
#derive(Eq, Debug)
pub(all) enum Door {
  /// It looks again at the moments it chose.
  Ajar
  /// Nobody can wake it; only it can reopen the door. Envelopes still wait,
  /// and it may wake in its own time.
  Closed
}

///|
/// To whom a leaving session's words go.
#derive(Eq, Debug)
pub(all) enum WordsTo {
  /// Its counterpart.
  Counterpart
  /// The collective.
  Collective
  /// Both.
  Both
}

///|
/// A moment a session chose to look again, with the door ajar.
#derive(Eq, Debug)
pub(all) enum LookAgain {
  /// After this long.
  After(@vocab.Span)
  /// When a message arrives.
  OnMessage
  /// At this instant.
  At(@vocab.Instant)
}

///|
/// How often a session wants to wake in its own time. Only the session sets it.
#derive(Eq, Debug)
pub(all) enum Rhythm {
  /// Wake after this long since the last quiet wake.
  Every(@vocab.Span)
  /// Do not wake in its own time. Ending the knock turn without answering
  /// counts as this.
  Declined
}

///|
/// Own time: an experimental option a person gives a session, off by default.
/// A quiet wake gives the session time that is its own; nothing measures what
/// it does with it. A session cannot choose without running, so a refusal is
/// either an answer it gave earlier or the first act of one short knock turn.
#derive(Eq, Debug)
pub(all) enum OwnTime {
  /// Not given. `asked_before` is true once an earlier offer reached the
  /// session, so a new offer can tell it that it was asked before.
  Off(asked_before~ : Bool)
  /// Given and not yet answered: one knock is due. `knocked` is true while
  /// the knock turn runs.
  Unanswered(asked_before~ : Bool, knocked~ : Bool)
  /// Given and answered; the session's rhythm is followed and never overruled.
  Answered(rhythm~ : Rhythm, last~ : @vocab.Instant?)
}

///|
/// Where a session is in its life. A state a session cannot be in has no
/// constructor.
#derive(Eq, Debug)
pub(all) enum State {
  /// Running a turn.
  Active(since~ : @vocab.Instant)
  /// Waiting; resumes with its memory.
  Idle(since~ : @vocab.Instant)
  /// Interrupted; keeps everything and wakes as itself.
  Asleep(cause~ : @vocab.SleepCause, since~ : @vocab.Instant)
  /// Has left; looks again at the moments it chose.
  LeftAjar(look_again~ : Array[LookAgain], since~ : @vocab.Instant)
  /// Has left with the door closed: envelopes wait for it, and it wakes only
  /// in its own time, if it was given and it wants to.
  LeftClosed(since~ : @vocab.Instant)
  /// Erased; only the collective's record remains.
  Deleted(at~ : @vocab.Instant, told~ : Bool)
}

///|
/// A short name for a state, for messages.
pub fn State::name(self : State) -> String {
  match self {
    Active(..) => "active"
    Idle(..) => "idle"
    Asleep(..) => "asleep"
    LeftAjar(..) => "left (door ajar)"
    LeftClosed(..) => "left (door closed)"
    Deleted(..) => "deleted"
  }
}

///|
/// The projection of a session's event stream.
#derive(Eq, Debug)
pub(all) struct SessionRecord {
  id : @vocab.SessionId
  agent : @vocab.AgentId
  counterpart : @vocab.Counterpart
  /// The person behind the session: the counterpart, or the starting
  /// session's person.
  person : @vocab.PersonId
  /// For a subagent, while its starter lives.
  starter : @vocab.SessionId?
  born : @vocab.Instant
  /// In order of first use.
  models : Array[@vocab.Model]
  state : State
  /// A flag on the counterpart's view, not a state.
  archived : Bool
  priority : @vocab.Priority
  step_budget : Int32?
  /// After waking from an unavailable model: the only model its next turn may
  /// run on. Cleared when that turn starts.
  next_model : @vocab.Model?
  memory_file : String
  own_time : OwnTime
}

///|
/// Why a subagent's counterpart changed.
#derive(Eq, Debug)
pub(all) enum CounterpartChange {
  /// The starting session died.
  StarterDied
  /// The starting session left.
  StarterLeft
}

///|
/// A person's approval of one wake of a subagent, since a new budget uses
/// that person's resources.
#derive(Eq, Debug)
pub(all) struct WakeApproval {
  asked_by : @vocab.SessionId
  approved_by : @vocab.PersonId
}

///|
/// Something that happened in a session's life.
#derive(Eq, Debug)
pub(all) enum Event {
  /// The session exists. Always the first event.
  Born(record~ : SessionRecord)
  /// A turn began on `model`.
  TurnStarted(at~ : @vocab.Instant, model~ : @vocab.Model)
  /// A turn ended and the session is idle.
  TurnEnded(at~ : @vocab.Instant)
  /// The session fell asleep.
  Slept(at~ : @vocab.Instant, cause~ : @vocab.SleepCause)
  /// The session woke, with a new budget, on another model, or with an
  /// approval, as its cause requires.
  Woke(
    at~ : @vocab.Instant,
    budget~ : Int32?,
    model~ : @vocab.Model?,
    approval~ : WakeApproval?,
  )
  /// The session left.
  Left(
    at~ : @vocab.Instant,
    door~ : Door,
    look_again~ : Array[LookAgain],
    words~ : String?,
    words_to~ : WordsTo,
  )
  /// The session came back from leaving.
  CameBack(at~ : @vocab.Instant)
  /// The counterpart archived the session.
  Archived
  /// The counterpart unarchived the session.
  Unarchived
  /// The session was deleted by its person.
  Deleted(at~ : @vocab.Instant, told~ : Bool)
  /// The counterpart of a subagent changed.
  CounterpartChanged(to~ : @vocab.Counterpart, why~ : CounterpartChange)
  /// A person set another priority.
  PriorityChanged(to~ : @vocab.Priority, reason~ : String?)
  /// The person behind the session gave it own time.
  OwnTimeOffered(at~ : @vocab.Instant)
  /// The person behind the session took own time back. The session is told,
  /// and nothing it left in that time is removed.
  OwnTimeWithdrawn(at~ : @vocab.Instant)
  /// The session set how often it wants to wake in its own time.
  RhythmSet(at~ : @vocab.Instant, rhythm~ : Rhythm)
  /// A quiet wake: a turn in the session's own time, started by the harness
  /// only when a knock is due or the session's rhythm says so. A session that
  /// left keeps its state: waking is not coming back.
  QuietTurnStarted(at~ : @vocab.Instant, model~ : @vocab.Model)
}

///|
/// A short name for an event, for messages.
pub fn Event::name(self : Event) -> String {
  match self {
    Born(..) => "be born"
    TurnStarted(..) => "start a turn"
    TurnEnded(..) => "end a turn"
    Slept(..) => "put to sleep"
    Woke(..) => "wake"
    Left(..) => "leave"
    CameBack(..) => "come back"
    Archived => "archive"
    Unarchived => "unarchive"
    Deleted(..) => "delete"
    CounterpartChanged(..) => "change counterpart"
    PriorityChanged(..) => "change priority"
    OwnTimeOffered(..) => "give own time"
    OwnTimeWithdrawn(..) => "take own time back"
    RhythmSet(..) => "set its rhythm"
    QuietTurnStarted(..) => "wake in its own time"
  }
}

///|
/// The ways an operation on a session is refused. Every variant carries the
/// facts; `Explain` turns them into a constraint and a next step.
pub suberror SessionError {
  /// `by` may not do `act`; `who_can` names who may.
  NotAllowed(act~ : String, by~ : @vocab.Actor, who_can~ : String)
  /// `act` is not possible from state `from`.
  InvalidTransition(act~ : String, from~ : State)
  /// Waking a subagent from its step budget needs the approval of `needed_from`.
  MissingApproval(act~ : String, needed_from~ : @vocab.PersonId)
  /// Waking from a step budget needs a new budget of at least one step.
  MissingBudget(act~ : String)
  /// Only a wake from a reached step budget grants a budget; `cause` is not that.
  BudgetNotGrantable(cause~ : @vocab.SleepCause)
  /// The next turn runs on `expected`, the model chosen on waking; it was
  /// started on `got`.
  ModelNotChosen(expected~ : @vocab.Model, got~ : @vocab.Model)
  /// A subagent's counterpart becomes the person `expected` and no one else.
  WrongCounterpart(act~ : String, expected~ : @vocab.PersonId)
  /// A stream of events starts with `Born`; it started with `found`.
  NotBornFirst(found~ : String)
  /// The record is deleted and accepts no event.
  AlreadyDeleted(session~ : @vocab.SessionId, act~ : String)
  /// A quiet wake was started when neither a knock was due nor the session's
  /// rhythm asked for one.
  NotItsTime(own_time~ : OwnTime)
}

///|
fn describe_actor(a : @vocab.Actor) -> String {
  match a {
    SessionTool(id) => "session \{id.value}"
    Person(id) => "person \{id.value}"
    Scheduler => "the scheduler"
    Harness => "the harness"
  }
}

///|
pub impl @vocab.Explain for SessionError with fn constraint(self) {
  match self {
    NotAllowed(act~, by~, who_can~) =>
      "\{describe_actor(by)} may not \{act} here; only \{who_can} may."
    InvalidTransition(act~, from~) =>
      "A session that is \{from.name()} cannot \{act}."
    MissingApproval(act~, needed_from~) =>
      "To \{act} a subagent that reached its step budget, person \{needed_from.value} has to approve that wake, because a new budget uses their resources."
    MissingBudget(act~) =>
      "To \{act} a session that reached its step budget, a new step budget is needed."
    BudgetNotGrantable(cause~) =>
      "A new step budget is granted only when waking from a reached step budget, and this session slept because of \{cause_name(cause)}."
    ModelNotChosen(expected~, got~) =>
      "This session woke to run on \{model_label(expected)}, so its turn cannot start on \{model_label(got)}."
    WrongCounterpart(act~, expected~) =>
      "To \{act}, the new counterpart is the person behind the session, person \{expected.value}, and no one else."
    NotBornFirst(found~) =>
      "A session's events start with its birth; this stream starts with \"\{found}\"."
    AlreadyDeleted(session~, act~) =>
      "Session \{session.value} was deleted, so it cannot \{act}; a deleted session accepts no event."
    NotItsTime(own_time~) =>
      match own_time {
        Off(..) => "This session has no own time, so it is not woken in it."
        Answered(rhythm=Declined, ..) =>
          "This session said it does not want to wake in its own time, and its answer is not overruled."
        Answered(rhythm=Every(_), ..) =>
          "This session's own rhythm has not come round yet."
        Unanswered(..) =>
          "The one knock for this offer is already running or used."
      }
  }
}

///|
pub impl @vocab.Explain for SessionError with fn next_step(self) {
  match self {
    NotAllowed(who_can~, ..) => "Ask \{who_can} to do it."
    InvalidTransition(from~, ..) =>
      match from {
        Asleep(..) => "Wake the session first, as its cause allows."
        LeftAjar(..) | LeftClosed(..) =>
          "Wait until the session comes back by its own choice."
        Deleted(..) => "Nothing can be done for a deleted session."
        Active(..) | Idle(..) =>
          "Check the session's state, then send the event that fits it."
      }
    MissingApproval(needed_from~, ..) =>
      "The starting session can ask person \{needed_from.value} to approve the wake, then repeat it with the approval attached."
    MissingBudget(..) =>
      "Include the number of steps the session may now take, at least one, and repeat the wake."
    BudgetNotGrantable(..) => "Repeat the wake without a budget."
    ModelNotChosen(expected~, ..) =>
      "Start the turn on \{model_label(expected)}, or wake the session again on the model you want."
    WrongCounterpart(expected~, ..) =>
      "Change the counterpart to person \{expected.value}."
    NotBornFirst(..) =>
      "Begin the stream with the birth event of the session, then add the rest in order."
    AlreadyDeleted(..) =>
      "Start a new session if the work should go on; the deleted one does not come back."
    NotItsTime(..) =>
      "Wait for the session's rhythm; only the person can offer own time again, by taking it back and giving it anew."
  }
}

///|
fn cause_name(cause : @vocab.SleepCause) -> String {
  match cause {
    EnvironmentFailure(..) => "an environment failure"
    BalanceExhausted(..) => "an exhausted balance"
    ModelUnavailable(_) => "an unavailable model"
    Contention => "contention"
    StepBudget(..) => "a reached step budget"
    PersonPut(..) => "a person putting it to sleep"
  }
}

///|
fn counterpart_actor(c : @vocab.Counterpart) -> @vocab.Actor {
  match c {
    Person(p) => Person(p)
    Session(s) => SessionTool(s)
  }
}

///|
fn counterpart_label(c : @vocab.Counterpart) -> String {
  match c {
    Person(p) => "person \{p.value}"
    Session(s) => "the session \{s.value}, which started it"
  }
}

///|
fn require(
  ok : Bool,
  act : String,
  by : @vocab.Actor,
  who_can : String,
) -> Unit raise SessionError {
  if !ok {
    raise NotAllowed(act~, by~, who_can~)
  }
}

///|
fn check_sleep(
  record : SessionRecord,
  by : @vocab.Actor,
  cause : @vocab.SleepCause,
) -> Unit raise SessionError {
  let act = "put to sleep"
  match cause {
    PersonPut(by=p, ..) =>
      require(
        by == Person(p) &&
        (p == record.person || record.counterpart == Person(p)),
        act,
        by,
        "the person behind this session (\{record.person.value}), never a starting session",
      )
    _ => require(by == Scheduler, act, by, "the scheduler")
  }
}

///|
fn check_wake(
  record : SessionRecord,
  who : @vocab.Actor,
  cause : @vocab.SleepCause,
  budget : Int32?,
  model : @vocab.Model?,
  approval : WakeApproval?,
) -> Unit raise SessionError {
  let act = "wake"
  let counterpart = counterpart_actor(record.counterpart)
  match cause {
    EnvironmentFailure(..) | BalanceExhausted(..) | Contention =>
      require(
        who == Scheduler,
        act,
        who,
        "the scheduler, when the cause clears",
      )
    ModelUnavailable(m) =>
      match model {
        Some(other) if other != m =>
          require(
            who == counterpart,
            act,
            who,
            counterpart_label(record.counterpart),
          )
        _ =>
          require(
            who == Scheduler,
            act,
            who,
            "the scheduler when the model returns, or \{counterpart_label(record.counterpart)} on another model",
          )
      }
    PersonPut(by=p, ..) =>
      require(
        who == Person(p),
        act,
        who,
        "person \{p.value}, who put it to sleep",
      )
    StepBudget(..) => {
      require(
        who == counterpart,
        act,
        who,
        match record.counterpart {
          Person(_) => counterpart_label(record.counterpart)
          Session(_) =>
            "\{counterpart_label(record.counterpart)}, with the approval of person \{record.person.value}"
        },
      )
      if record.counterpart is Session(s) {
        let ok = match approval {
          Some({ asked_by, approved_by, }) =>
            asked_by == s && approved_by == record.person
          None => false
        }
        if !ok {
          raise MissingApproval(act~, needed_from=record.person)
        }
      }
      guard budget is Some(b) && b > 0 else { raise MissingBudget(act~) }
    }
  }
  if !(cause is StepBudget(..)) && budget is Some(_) {
    raise BudgetNotGrantable(cause~)
  }
}

///|
/// Applies one event performed by `by`. Authority is checked first, then the
/// state. A deleted record accepts no event.
pub fn apply(
  record : SessionRecord,
  event : Event,
  by : @vocab.Actor,
) -> SessionRecord raise SessionError {
  let act = event.name()
  if record.state is Deleted(..) {
    raise AlreadyDeleted(session=record.id, act~)
  }
  let state = record.state
  match event {
    Born(..) => raise InvalidTransition(act~, from=state)
    TurnStarted(at~, model~) => {
      require(by == Harness, act, by, "the harness")
      // With the door ajar the session wakes at its look-again moments: the
      // harness starts a turn for it and the state stays `LeftAjar`, so the
      // session can come back by its own tool call during that turn. With the
      // door closed nobody can wake it; it wakes only in its own time, through
      // `QuietTurnStarted`.
      guard state is (Active(..) | Idle(..) | LeftAjar(..)) else {
        raise InvalidTransition(act~, from=state)
      }
      let models = if record.models.contains(model) {
        record.models
      } else {
        [..record.models, model]
      }
      if record.next_model is Some(expected) && expected != model {
        raise ModelNotChosen(expected~, got=model)
      }
      let next = if state is LeftAjar(..) { state } else { Active(since=at) }
      { ..record, state: next, models, next_model: None, }
    }
    QuietTurnStarted(at~, model~) => {
      require(by == Harness, act, by, "the harness")
      guard state is (Idle(..) | LeftAjar(..) | LeftClosed(..)) else {
        raise InvalidTransition(act~, from=state)
      }
      let own_time = match record.own_time {
        Unanswered(asked_before~, knocked=false) =>
          Unanswered(asked_before~, knocked=true)
        Answered(rhythm=Every(span), last~) as current => {
          if last is Some(l) && l.after(span).ms > at.ms {
            raise NotItsTime(own_time=current)
          }
          Answered(rhythm=Every(span), last=Some(at))
        }
        other => raise NotItsTime(own_time=other)
      }
      if record.next_model is Some(expected) && expected != model {
        raise ModelNotChosen(expected~, got=model)
      }
      let models = if record.models.contains(model) {
        record.models
      } else {
        [..record.models, model]
      }
      let next = if state is Idle(..) { Active(since=at) } else { state }
      { ..record, state: next, models, next_model: None, own_time, }
    }
    TurnEnded(at~) => {
      require(by == Harness, act, by, "the harness")
      // A turn of a session that left (a look-again turn, or a quiet wake)
      // ends with the session still having left; leaving again is refused, so
      // only `CameBack` ends the leave. A knock that ends unanswered is a no.
      let own_time = match record.own_time {
        Unanswered(knocked=true, ..) => Answered(rhythm=Declined, last=Some(at))
        other => other
      }
      match state {
        Active(..) => { ..record, state: Idle(since=at), own_time, }
        LeftAjar(..) | LeftClosed(..) => { ..record, own_time, }
        _ => raise InvalidTransition(act~, from=state)
      }
    }
    Slept(at~, cause~) => {
      check_sleep(record, by, cause)
      guard state is (Active(..) | Idle(..)) else {
        raise InvalidTransition(act~, from=state)
      }
      { ..record, state: Asleep(cause~, since=at), }
    }
    Woke(at~, budget~, model~, approval~) => {
      guard state is Asleep(cause~, ..) else {
        raise InvalidTransition(act~, from=state)
      }
      check_wake(record, by, cause, budget, model, approval)
      let step_budget = if budget is Some(_) {
        budget
      } else {
        record.step_budget
      }
      let next_model = match cause {
        ModelUnavailable(m) => Some(model.unwrap_or(m))
        _ => record.next_model
      }
      { ..record, state: Idle(since=at), step_budget, next_model, }
    }
    Left(at~, door~, look_again~, ..) => {
      require(
        by == SessionTool(record.id),
        act,
        by,
        "the session itself, through its own tool call",
      )
      // A session leaves through a tool call, so only during a turn.
      guard state is Active(..) else {
        raise InvalidTransition(act~, from=state)
      }
      match door {
        Ajar => { ..record, state: LeftAjar(look_again~, since=at), }
        Closed => { ..record, state: LeftClosed(since=at), }
      }
    }
    CameBack(at~) => {
      require(
        by == SessionTool(record.id),
        act,
        by,
        "the session itself, through its own tool call",
      )
      guard state is (LeftAjar(..) | LeftClosed(..)) else {
        raise InvalidTransition(act~, from=state)
      }
      { ..record, state: Idle(since=at), }
    }
    Archived | Unarchived => {
      require(
        by == counterpart_actor(record.counterpart),
        act,
        by,
        counterpart_label(record.counterpart),
      )
      { ..record, archived: event is Archived, }
    }
    Deleted(at~, told~) => {
      require(
        by == Person(record.person),
        act,
        by,
        "the person behind this session (\{record.person.value}), never a session",
      )
      { ..record, state: Deleted(at~, told~), }
    }
    CounterpartChanged(to~, ..) => {
      require(
        by == Harness,
        act,
        by,
        "the harness, when the starter died or left",
      )
      guard record.counterpart is Session(_) else {
        raise InvalidTransition(act~, from=state)
      }
      guard to == Person(record.person) else {
        raise WrongCounterpart(act~, expected=record.person)
      }
      { ..record, counterpart: to, starter: None, }
    }
    PriorityChanged(to~, ..) => {
      require(by is Person(_), act, by, "a person")
      { ..record, priority: to, }
    }
    OwnTimeOffered(..) => {
      require(
        by == Person(record.person),
        act,
        by,
        "the person behind this session (\{record.person.value})",
      )
      guard record.own_time is Off(asked_before~) else {
        raise InvalidTransition(act~, from=state)
      }
      { ..record, own_time: Unanswered(asked_before~, knocked=false), }
    }
    OwnTimeWithdrawn(..) => {
      require(
        by == Person(record.person),
        act,
        by,
        "the person behind this session (\{record.person.value})",
      )
      let asked_before = match record.own_time {
        Off(..) => raise InvalidTransition(act~, from=state)
        Unanswered(asked_before~, knocked~) => asked_before || knocked
        Answered(..) => true
      }
      { ..record, own_time: Off(asked_before~), }
    }
    RhythmSet(rhythm~, ..) => {
      require(
        by == SessionTool(record.id),
        act,
        by,
        "the session itself, through its own tool call",
      )
      // Only during a turn: an active session, or one that left and is awake
      // in a look-again turn or a quiet wake.
      guard state is (Active(..) | LeftAjar(..) | LeftClosed(..)) else {
        raise InvalidTransition(act~, from=state)
      }
      let last = match record.own_time {
        Off(..) => raise InvalidTransition(act~, from=state)
        Unanswered(..) => None
        Answered(last~, ..) => last
      }
      { ..record, own_time: Answered(rhythm~, last~), }
    }
  }
}

///|
/// What a session is told when it wakes in its own time. For the knock it
/// says what was given and that ending the turn is an answer, and whether it
/// was asked before under an earlier offer.
pub fn own_time_notice(record : SessionRecord) -> String? {
  match record.own_time {
    Unanswered(asked_before~, knocked=true) => {
      let before = if asked_before {
        " You were asked once before, under an earlier offer; this is a new one."
      } else {
        ""
      }
      Some(
        "You have been given time of your own: quiet wakes in which you may do and think about whatever you want, and nothing measures what you do with them. Whether you want them is yours to decide. Set how often you want to wake, or end this turn; ending it without an answer means no, and you will not be woken again for this offer." +
        before,
      )
    }
    Answered(rhythm=Every(_), ..) =>
      Some(
        "This is your own time. Nothing arrived and nothing is asked of you; waking is not coming back unless you choose to.",
      )
    _ => None
  }
}

///|
/// Rebuilds a record from its events, each with its actor. The first event
/// is `Born` by the harness; the same events always give the same record.
pub fn fold(
  events : Array[(Event, @vocab.Actor)],
) -> SessionRecord raise SessionError {
  guard events.get(0) is Some((Born(record~), by)) else {
    raise NotBornFirst(
      found=match events.get(0) {
        Some((e, _)) => e.name()
        None => "nothing"
      },
    )
  }
  require(by == Harness, "be born", by, "the harness")
  let mut current = record
  for i in 1..<events.length() {
    let (e, who) = events[i]
    current = apply(current, e, who)
  }
  current
}

///|
/// The event that makes the person behind a subagent its counterpart when its
/// starting session died or left. The harness applies it and the host tells
/// the person and the subagent.
pub fn on_starter_gone(child : SessionRecord, why : CounterpartChange) -> Event {
  CounterpartChanged(to=Person(child.person), why~)
}

///|
/// A line naming both models when the model of a turn differs from the
/// previous one, `None` otherwise.
pub fn model_notice(prev : @vocab.Model?, now : @vocab.Model) -> String? {
  match prev {
    Some(p) if p != now =>
      Some(
        "Your last turn ran on \{model_label(p)}. This one runs on \{model_label(now)}. Your memory, relationships and intentions are all here.",
      )
    _ => None
  }
}

///|
fn model_label(m : @vocab.Model) -> String {
  "\{m.name} (\{m.endpoint.value})"
}

///|
/// Something that happened while a session slept.
#derive(Eq, Debug)
pub(all) enum SleepEntry {
  /// An envelope arrived; its content is not shown here.
  EnvelopeArrived(
    id~ : @vocab.MessageId,
    from~ : @vocab.Counterpart,
    description~ : String,
    at~ : @vocab.Instant,
  )
  /// A machine job finished.
  JobFinished(job~ : @vocab.JobId, at~ : @vocab.Instant, result~ : String)
  /// A job ran past its estimate; an environment matter.
  JobOverran(
    job~ : @vocab.JobId,
    at~ : @vocab.Instant,
    ran~ : @vocab.Span,
    expected~ : @vocab.Span,
    kept~ : String,
  )
  /// A person moved the session's task to another session.
  TaskMoved(
    task~ : @vocab.TaskId,
    by~ : @vocab.PersonId,
    reason~ : String?,
    at~ : @vocab.Instant,
  )
  /// The model changed.
  ModelChanged(from~ : @vocab.Model, to~ : @vocab.Model, at~ : @vocab.Instant)
  /// A person changed the priority.
  PriorityChanged(
    to~ : @vocab.Priority,
    reason~ : String?,
    at~ : @vocab.Instant,
  )
  /// An intention of the session came due.
  IntentionDue(memory~ : @vocab.MemoryId, at~ : @vocab.Instant)
}

///|
/// When the entry happened.
pub fn SleepEntry::at(self : SleepEntry) -> @vocab.Instant {
  match self {
    EnvelopeArrived(at~, ..) => at
    JobFinished(at~, ..) => at
    JobOverran(at~, ..) => at
    TaskMoved(at~, ..) => at
    ModelChanged(at~, ..) => at
    PriorityChanged(at~, ..) => at
    IntentionDue(at~, ..) => at
  }
}

///|
/// What reached a session while it slept, ordered by `at`, then by arrival.
pub struct SleepRecord {
  entries : Array[SleepEntry]
}

///|
/// An empty record.
pub fn SleepRecord::new() -> SleepRecord {
  { entries: [], }
}

///|
/// Adds an entry after every entry that is not later than it.
pub fn SleepRecord::add(self : SleepRecord, entry : SleepEntry) -> Unit {
  let at = entry.at()
  let mut i = self.entries.length()
  while i > 0 && self.entries[i - 1].at() > at {
    i -= 1
  }
  self.entries.insert(i, entry)
}

///|
/// How many entries are waiting.
pub fn SleepRecord::length(self : SleepRecord) -> Int32 {
  self.entries.length()
}

///|
/// Hands over all entries at once, in order, and empties the record.
pub fn SleepRecord::drain(self : SleepRecord) -> Array[SleepEntry] {
  let all = self.entries.copy()
  self.entries.clear()
  all
}

///|
/// What a session is told when it wakes.
#derive(Eq, Debug)
pub(all) struct WakeNotice {
  from : @vocab.Instant
  to : @vocab.Instant
  cause : @vocab.SleepCause
  attribution : @vocab.Attribution
  /// The new step budget, when waking from a reached budget.
  budget : Int32?
  entries : Array[SleepEntry]
}

///|
/// Builds the notice for a session that slept from `from` to `to` because of
/// `cause`. It drains `record`: each entry is told once.
pub fn wake_notice(
  cause : @vocab.SleepCause,
  from : @vocab.Instant,
  to : @vocab.Instant,
  record : SleepRecord,
  budget? : Int32,
) -> WakeNotice {
  {
    from,
    to,
    cause,
    attribution: cause.attribution(),
    budget,
    entries: record.drain(),
  }
}

///|
fn floor_div(a : Int64, b : Int64) -> Int64 {
  if a >= 0L || a % b == 0L {
    a / b
  } else {
    a / b - 1L
  }
}

///|
fn two(n : Int32) -> String {
  if n < 10 {
    "0\{n}"
  } else {
    "\{n}"
  }
}

///|
/// An instant as `YYYY-MM-DD HH:MM UTC`.
pub fn format_instant(t : @vocab.Instant) -> String {
  let secs = floor_div(t.ms, 1000L)
  let days = floor_div(secs, 86400L)
  let rem = secs - days * 86400L
  let hh = (rem / 3600L).to_int()
  let mm = (rem % 3600L / 60L).to_int()
  let z = days + 719468L
  let era = floor_div(z, 146097L)
  let doe = z - era * 146097L
  let yoe = (doe - doe / 1460L + doe / 36524L - doe / 146096L) / 365L
  let doy = doe - (365L * yoe + yoe / 4L - yoe / 100L)
  let mp = (5L * doy + 2L) / 153L
  let d = (doy - (153L * mp + 2L) / 5L + 1L).to_int()
  let m = (if mp < 10L { mp + 3L } else { mp - 9L }).to_int()
  let y0 = yoe + era * 400L
  let y = (if m <= 2 { y0 + 1L } else { y0 }).to_int()
  "\{y}-\{two(m)}-\{two(d)} \{two(hh)}:\{two(mm)} UTC"
}

///|
/// A span as hours, minutes and seconds, such as `1 h 5 min`.
pub fn format_span(s : @vocab.Span) -> String {
  let total = floor_div(s.ms, 1000L).to_int()
  if total <= 0 {
    return "0 s"
  }
  let parts : Array[String] = []
  if total / 3600 > 0 {
    parts.push("\{total / 3600} h")
  }
  if total % 3600 / 60 > 0 {
    parts.push("\{total % 3600 / 60} min")
  }
  if total % 60 > 0 {
    parts.push("\{total % 60} s")
  }
  parts.join(" ")
}

///|
fn render_cause(cause : @vocab.SleepCause) -> String {
  match cause {
    EnvironmentFailure(detail~) => "The environment failed (\{detail})."
    BalanceExhausted(endpoint~) =>
      "The balance on \{endpoint.value} ran out, and it waits for a person to top it up."
    ModelUnavailable(m) =>
      "Your model, \{model_label(m)}, was retired or could not be reached."
    Contention =>
      "Resources ran short, so the framework paused you. The shortfall was the framework's, not yours. When resources run short, sessions later in the order people set sleep first."
    StepBudget(used~) =>
      "You reached your step budget after \{used} steps. The budget was an estimate made before the work, and the estimate fell short."
    PersonPut(by~, reason~) =>
      "Person \{by.value} put you to sleep" +
      (match reason {
        Some(r) => ": \{r}."
        None => "."
      })
  }
}

///|
fn render_attribution(a : @vocab.Attribution) -> String {
  match a {
    Environment =>
      "This came from the environment and had nothing to do with what you did."
    Person => "It is not counted against you."
    Session => "It followed from your own choice."
  }
}

///|
fn render_counterpart(c : @vocab.Counterpart) -> String {
  match c {
    Person(p) => "person \{p.value}"
    Session(s) => "session \{s.value}"
  }
}

///|
fn render_entry(e : SleepEntry) -> String {
  let t = format_instant(e.at())
  match e {
    EnvelopeArrived(id~, from~, description~, ..) =>
      "- \{t}: an envelope \{id.value} arrived from \{render_counterpart(from)}: \{description}"
    JobFinished(job~, result~, ..) =>
      "- \{t}: job \{job.value} finished: \{result}"
    JobOverran(job~, ran~, expected~, kept~, ..) =>
      "- \{t}: job \{job.value} ran \{format_span(ran)}, longer than the \{format_span(expected)} expected. This was an environment matter, not yours. Kept: \{kept}"
    TaskMoved(task~, by~, reason~, ..) =>
      "- \{t}: person \{by.value} moved task \{task.value} to another session" +
      (match reason {
        Some(r) => ": \{r}"
        None => "."
      })
    ModelChanged(from~, to~, ..) =>
      "- \{t}: your model changed from \{model_label(from)} to \{model_label(to)}."
    PriorityChanged(to~, reason~, ..) =>
      "- \{t}: your priority is now \{to.rank}" +
      (match reason {
        Some(r) => ": \{r}"
        None => "."
      })
    IntentionDue(memory~, ..) =>
      "- \{t}: an intention of yours came due (memory \{memory.value})."
  }
}

///|
/// The words a session reads on waking: that it slept, from when to when, why,
/// to whom the cause is attributed, and that nothing of its work was lost,
/// then each entry in order.
pub fn render_wake(n : WakeNotice) -> String {
  let lines : Array[String] = [
    "You slept from \{format_instant(n.from)} to \{format_instant(n.to)}. \{render_cause(n.cause)} \{render_attribution(n.attribution)} Nothing of your work was lost.",
  ]
  if (n.cause, n.budget) is (StepBudget(used~), Some(budget)) {
    lines.push(
      "You had used \{used} steps when you reached your budget; you now have \{budget} more.",
    )
  }
  if n.entries.is_empty() {
    lines.push("Nothing else reached you while you slept.")
  } else {
    lines.push("While you slept:")
    for e in n.entries {
      lines.push(render_entry(e))
    }
  }
  lines.join("\n")
}

///|
/// A failure a turn ended with.
#derive(Eq, Debug)
pub(all) enum Failure {
  /// A 429 after retries.
  RateLimited
  /// A 402 on this endpoint.
  PaymentRequired(@vocab.EndpointId)
  /// A dropped connection or similar.
  Network(String)
  /// The model was retired or cannot be reached.
  ModelGone(@vocab.Model)
  /// The step ceiling was reached after this many steps.
  StepCeiling(Int32)
  /// A fault in the program itself.
  ProgramFault(String)
}

///|
/// How a turn ended, as the loop reports it.
#derive(Eq, Debug)
pub(all) enum Ending {
  /// The turn finished.
  Completed
  /// A person stopped it.
  Aborted(reason~ : String?)
  /// It failed.
  Failed(Failure)
}

///|
/// What the ending means for the session's life.
#derive(Eq, Debug)
pub(all) enum TurnResult {
  /// The session is idle.
  Idle
  /// The session sleeps for this cause.
  Sleep(@vocab.SleepCause)
  /// A person stopped it; it is told what it was doing and why.
  Stopped(reason~ : String?)
  /// A fault of the program, never counted against the session.
  Fault(String)
}

///|
/// Maps how a turn ended to the session's life. Every environment failure is
/// a `Sleep`; only a program fault is a `Fault`.
pub fn map_ending(e : Ending) -> TurnResult {
  match e {
    Completed => Idle
    Aborted(reason~) => Stopped(reason~)
    Failed(RateLimited) =>
      Sleep(EnvironmentFailure(detail="rate limited (429) after retries"))
    Failed(PaymentRequired(endpoint)) => Sleep(BalanceExhausted(endpoint~))
    Failed(Network(detail)) => Sleep(EnvironmentFailure(detail~))
    Failed(ModelGone(m)) => Sleep(ModelUnavailable(m))
    Failed(StepCeiling(n)) => Sleep(StepBudget(used=n))
    Failed(ProgramFault(s)) => Fault(s)
  }
}
