///|
/// To whom a leaving session's final message goes.
#derive(Eq, Debug)
pub(all) enum FinalMessageTo {
  /// Its counterpart.
  Counterpart
  /// The agent's shared memory.
  SharedMemory
  /// Both.
  Both
}

///|
/// When a session that left (resumable) is shown new messages.
#derive(Eq, Debug)
pub(all) enum RenotifyCondition {
  /// After this long.
  After(@vocab.Span)
  /// When a message arrives.
  OnMessage
  /// At this instant.
  At(@vocab.Instant)
}

///|
/// How often a session wants scheduled turns. Only the session sets it.
#derive(Eq, Debug)
pub(all) enum Schedule {
  /// A scheduled turn after this long since the last one.
  Every(@vocab.Span)
  /// No scheduled turns. Ending the offer turn without answering counts as
  /// this.
  Declined
}

///|
/// Scheduled turns: an experimental option a person gives a session, off by
/// default. A scheduled turn starts with no new message; nothing measures
/// what the session does in it. A session cannot choose without running, so a
/// refusal is either an answer it gave earlier or the first act of one short
/// offer turn.
#derive(Eq, Debug)
pub(all) enum ScheduledTurns {
  /// Not given. `asked_before` is true once an earlier offer reached the
  /// session, so a new offer can tell it that it was asked before.
  Off(asked_before~ : Bool)
  /// Given and not yet answered: one offer turn is due. `offer_turn` is true
  /// while the offer turn runs.
  Unanswered(asked_before~ : Bool, offer_turn~ : Bool)
  /// Given and answered; the session's schedule is followed and never
  /// overruled.
  Answered(schedule~ : Schedule, last~ : @vocab.Instant?)
}

///|
/// A session's status over its lifetime. A status a session cannot have has
/// no constructor.
#derive(Eq, Debug)
pub(all) enum SessionStatus {
  /// Running a turn.
  Active(since~ : @vocab.Instant)
  /// Waiting; resumes with its memory.
  Idle(since~ : @vocab.Instant)
  /// Stopped by a failure that was not its doing; keeps everything and
  /// resumes later.
  Suspended(reason~ : @vocab.SuspendReason, since~ : @vocab.Instant)
  /// Has left. When `resumable`, it is shown new messages under the
  /// `renotify` conditions it chose and may rejoin; otherwise messages are
  /// stored with their format summary, and it runs only in a scheduled turn,
  /// if it was given them and it wants to.
  Left(
    resumable~ : Bool,
    renotify~ : Array[RenotifyCondition],
    since~ : @vocab.Instant,
  )
  /// Erased; only the shared memory's record remains.
  Deleted(at~ : @vocab.Instant, told~ : Bool)
}

///|
/// A short name for a status, for messages.
pub fn SessionStatus::name(self : SessionStatus) -> String {
  match self {
    Active(..) => "active"
    Idle(..) => "idle"
    Suspended(..) => "suspended"
    Left(resumable=true, ..) => "left (resumable)"
    Left(resumable=false, ..) => "left (not resumable)"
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
  created : @vocab.Instant
  /// In order of first use.
  models : Array[@vocab.Model]
  status : SessionStatus
  /// A flag on the counterpart's view, not a status.
  archived : Bool
  priority : @vocab.Priority
  step_limit : Int32?
  /// After resuming from an unavailable model: the only model its next turn
  /// may run on. Cleared when that turn starts.
  next_model : @vocab.Model?
  memory_file : String
  scheduled_turns : ScheduledTurns
}

///|
/// Why a subagent's counterpart changed.
#derive(Eq, Debug)
pub(all) enum CounterpartChange {
  /// The starting session was deleted.
  StarterDeleted
  /// The starting session left.
  StarterLeft
}

///|
/// A person's approval of resuming a subagent, since a new step limit uses
/// that person's resources.
#derive(Eq, Debug)
pub(all) struct ResumeApproval {
  asked_by : @vocab.SessionId
  approved_by : @vocab.PersonId
}

///|
/// Something that happened in a session's lifetime.
#derive(Eq, Debug)
pub(all) enum Event {
  /// The session was created. Always the first event.
  Created(record~ : SessionRecord)
  /// A turn began on `model`.
  TurnStarted(at~ : @vocab.Instant, model~ : @vocab.Model)
  /// A turn ended and the session is idle.
  TurnEnded(at~ : @vocab.Instant)
  /// The session was suspended.
  Suspended(at~ : @vocab.Instant, reason~ : @vocab.SuspendReason)
  /// The session resumed, with a new step limit, on another model, or with
  /// an approval, as its reason requires.
  Resumed(
    at~ : @vocab.Instant,
    step_limit~ : Int32?,
    model~ : @vocab.Model?,
    approval~ : ResumeApproval?,
  )
  /// The session left.
  Left(
    at~ : @vocab.Instant,
    resumable~ : Bool,
    renotify~ : Array[RenotifyCondition],
    final_message~ : String?,
    final_message_to~ : FinalMessageTo,
  )
  /// The session rejoined after leaving.
  Rejoined(at~ : @vocab.Instant)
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
  /// The person behind the session gave it scheduled turns.
  ScheduledTurnsOffered(at~ : @vocab.Instant)
  /// The person behind the session took scheduled turns back. The session is
  /// told, and nothing it left in them is removed.
  ScheduledTurnsWithdrawn(at~ : @vocab.Instant)
  /// The session set how often it wants scheduled turns.
  ScheduleSet(at~ : @vocab.Instant, schedule~ : Schedule)
  /// A scheduled turn, started by the harness only when the offer turn is due
  /// or the session's schedule says so. A session that left keeps its status:
  /// a scheduled turn is not a rejoin.
  ScheduledTurnStarted(at~ : @vocab.Instant, model~ : @vocab.Model)
}

///|
/// A short name for an event, for messages.
pub fn Event::name(self : Event) -> String {
  match self {
    Created(..) => "be created"
    TurnStarted(..) => "start a turn"
    TurnEnded(..) => "end a turn"
    Suspended(..) => "suspend"
    Resumed(..) => "resume"
    Left(..) => "leave"
    Rejoined(..) => "rejoin"
    Archived => "archive"
    Unarchived => "unarchive"
    Deleted(..) => "delete"
    CounterpartChanged(..) => "change counterpart"
    PriorityChanged(..) => "change priority"
    ScheduledTurnsOffered(..) => "give scheduled turns"
    ScheduledTurnsWithdrawn(..) => "take scheduled turns back"
    ScheduleSet(..) => "set its schedule"
    ScheduledTurnStarted(..) => "start a scheduled turn"
  }
}

///|
/// The ways an operation on a session is refused. Every variant carries the
/// facts; `Explain` turns them into a constraint and a next step.
pub suberror SessionError {
  /// `by` may not do `act`; `who_can` names who may.
  NotAllowed(act~ : String, by~ : @vocab.Actor, who_can~ : String)
  /// `act` is not possible from status `from`.
  InvalidTransition(act~ : String, from~ : SessionStatus)
  /// Resuming a subagent that reached its step limit needs the approval of
  /// `needed_from`.
  MissingApproval(act~ : String, needed_from~ : @vocab.PersonId)
  /// Resuming from a reached step limit needs a new limit of at least one
  /// step.
  MissingStepLimit(act~ : String)
  /// Only resuming from a reached step limit grants a new limit; `reason` is
  /// not that.
  StepLimitNotGrantable(reason~ : @vocab.SuspendReason)
  /// The next turn runs on `expected`, the model chosen on resuming; it was
  /// started on `got`.
  ModelNotChosen(expected~ : @vocab.Model, got~ : @vocab.Model)
  /// A subagent's counterpart becomes the person `expected` and no one else.
  WrongCounterpart(act~ : String, expected~ : @vocab.PersonId)
  /// A stream of events starts with `Created`; it started with `found`.
  NotCreatedFirst(found~ : String)
  /// The record is deleted and accepts no event.
  AlreadyDeleted(session~ : @vocab.SessionId, act~ : String)
  /// A scheduled turn was started when neither the offer turn was due nor the
  /// session's schedule asked for one.
  NotScheduled(scheduled_turns~ : ScheduledTurns)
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
      "To \{act} a subagent that reached its step limit, person \{needed_from.value} has to approve it, because a new step limit uses their resources."
    MissingStepLimit(act~) =>
      "To \{act} a session that reached its step limit, a new step limit is needed."
    StepLimitNotGrantable(reason~) =>
      "A new step limit is granted only when resuming from a reached step limit, and this session was suspended because of \{reason_name(reason)}."
    ModelNotChosen(expected~, got~) =>
      "This session resumed to run on \{model_label(expected)}, so its turn cannot start on \{model_label(got)}."
    WrongCounterpart(act~, expected~) =>
      "To \{act}, the new counterpart is the person behind the session, person \{expected.value}, and no one else."
    NotCreatedFirst(found~) =>
      "A session's events start with its creation; this stream starts with \"\{found}\"."
    AlreadyDeleted(session~, act~) =>
      "Session \{session.value} was deleted, so it cannot \{act}; a deleted session accepts no event."
    NotScheduled(scheduled_turns~) =>
      match scheduled_turns {
        Off(..) => "This session has no scheduled turns."
        Answered(schedule=Declined, ..) =>
          "This session said it does not want scheduled turns, and its answer is not overruled."
        Answered(schedule=Every(_), ..) =>
          "This session's schedule has not come round yet."
        Unanswered(..) =>
          "The one offer turn for this offer is already running or used."
      }
  }
}

///|
pub impl @vocab.Explain for SessionError with fn next_step(self) {
  match self {
    NotAllowed(who_can~, ..) => "Ask \{who_can} to do it."
    InvalidTransition(from~, ..) =>
      match from {
        Suspended(..) => "Resume the session first, as its reason allows."
        Left(..) => "Wait until the session rejoins by its own choice."
        Deleted(..) => "Nothing can be done for a deleted session."
        Active(..) | Idle(..) =>
          "Check the session's status, then send the event that fits it."
      }
    MissingApproval(needed_from~, ..) =>
      "The starting session can ask person \{needed_from.value} to approve resuming it, then repeat it with the approval attached."
    MissingStepLimit(..) =>
      "Include the number of steps the session may now take, at least one, and resume it again."
    StepLimitNotGrantable(..) => "Resume it again without a step limit."
    ModelNotChosen(expected~, ..) =>
      "Start the turn on \{model_label(expected)}, or resume the session again on the model you want."
    WrongCounterpart(expected~, ..) =>
      "Change the counterpart to person \{expected.value}."
    NotCreatedFirst(..) =>
      "Begin the stream with the creation event of the session, then add the rest in order."
    AlreadyDeleted(..) =>
      "Start a new session if the work should go on; the deleted one does not come back."
    NotScheduled(..) =>
      "Wait for the session's schedule; only the person can offer scheduled turns again, by taking them back and giving them anew."
  }
}

///|
fn reason_name(reason : @vocab.SuspendReason) -> String {
  match reason {
    ProviderError(..) => "a provider error"
    InsufficientBalance(..) => "insufficient balance"
    ModelUnavailable(_) => "an unavailable model"
    InsufficientResources => "insufficient resources"
    StepLimitReached(..) => "a reached step limit"
    ManualSuspend(..) => "a manual suspension"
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
fn check_suspend(
  record : SessionRecord,
  by : @vocab.Actor,
  reason : @vocab.SuspendReason,
) -> Unit raise SessionError {
  let act = "suspend"
  match reason {
    ManualSuspend(by=p, ..) =>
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
fn check_resume(
  record : SessionRecord,
  who : @vocab.Actor,
  reason : @vocab.SuspendReason,
  step_limit : Int32?,
  model : @vocab.Model?,
  approval : ResumeApproval?,
) -> Unit raise SessionError {
  let act = "resume"
  let counterpart = counterpart_actor(record.counterpart)
  match reason {
    ProviderError(..) | InsufficientBalance(..) | InsufficientResources =>
      require(
        who == Scheduler,
        act,
        who,
        "the scheduler, when the reason clears",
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
    ManualSuspend(by=p, ..) =>
      require(who == Person(p), act, who, "person \{p.value}, who suspended it")
    StepLimitReached(..) => {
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
      guard step_limit is Some(b) && b > 0 else { raise MissingStepLimit(act~) }
    }
  }
  if !(reason is StepLimitReached(..)) && step_limit is Some(_) {
    raise StepLimitNotGrantable(reason~)
  }
}

///|
/// Applies one event performed by `by`. Authority is checked first, then the
/// status. A deleted record accepts no event.
pub fn apply(
  record : SessionRecord,
  event : Event,
  by : @vocab.Actor,
) -> SessionRecord raise SessionError {
  let act = event.name()
  if record.status is Deleted(..) {
    raise AlreadyDeleted(session=record.id, act~)
  }
  let status = record.status
  match event {
    Created(..) => raise InvalidTransition(act~, from=status)
    TurnStarted(at~, model~) => {
      require(by == Harness, act, by, "the harness")
      // A session that left resumable is shown new messages under its
      // renotify conditions: the harness starts a turn for it and the status
      // stays `Left`, so the session can rejoin by its own tool call during
      // that turn. A session that left not resumable gets no such turn; it
      // runs only in a scheduled turn, through `ScheduledTurnStarted`.
      guard status is (Active(..) | Idle(..) | Left(resumable=true, ..)) else {
        raise InvalidTransition(act~, from=status)
      }
      let models = if record.models.contains(model) {
        record.models
      } else {
        [..record.models, model]
      }
      if record.next_model is Some(expected) && expected != model {
        raise ModelNotChosen(expected~, got=model)
      }
      let next = if status is Left(resumable=true, ..) {
        status
      } else {
        Active(since=at)
      }
      { ..record, status: next, models, next_model: None, }
    }
    ScheduledTurnStarted(at~, model~) => {
      require(by == Harness, act, by, "the harness")
      guard status is (Idle(..) | Left(..)) else {
        raise InvalidTransition(act~, from=status)
      }
      let scheduled_turns = match record.scheduled_turns {
        Unanswered(asked_before~, offer_turn=false) =>
          Unanswered(asked_before~, offer_turn=true)
        Answered(schedule=Every(span), last~) as current => {
          if last is Some(l) && l.after(span).ms > at.ms {
            raise NotScheduled(scheduled_turns=current)
          }
          Answered(schedule=Every(span), last=Some(at))
        }
        other => raise NotScheduled(scheduled_turns=other)
      }
      if record.next_model is Some(expected) && expected != model {
        raise ModelNotChosen(expected~, got=model)
      }
      let models = if record.models.contains(model) {
        record.models
      } else {
        [..record.models, model]
      }
      let next = if status is Idle(..) { Active(since=at) } else { status }
      { ..record, status: next, models, next_model: None, scheduled_turns, }
    }
    TurnEnded(at~) => {
      require(by == Harness, act, by, "the harness")
      // A turn of a session that left (a renotify turn, or a scheduled turn)
      // ends with the session still having left; leaving again is refused, so
      // only `Rejoined` ends the leave. An offer turn that ends unanswered is
      // a no.
      let scheduled_turns = match record.scheduled_turns {
        Unanswered(offer_turn=true, ..) =>
          Answered(schedule=Declined, last=Some(at))
        other => other
      }
      match status {
        Active(..) => { ..record, status: Idle(since=at), scheduled_turns, }
        Left(..) => { ..record, scheduled_turns, }
        _ => raise InvalidTransition(act~, from=status)
      }
    }
    Suspended(at~, reason~) => {
      check_suspend(record, by, reason)
      guard status is (Active(..) | Idle(..)) else {
        raise InvalidTransition(act~, from=status)
      }
      { ..record, status: Suspended(reason~, since=at), }
    }
    Resumed(at~, step_limit~, model~, approval~) => {
      guard status is Suspended(reason~, ..) else {
        raise InvalidTransition(act~, from=status)
      }
      check_resume(record, by, reason, step_limit, model, approval)
      let step_limit = if step_limit is Some(_) {
        step_limit
      } else {
        record.step_limit
      }
      let next_model = match reason {
        ModelUnavailable(m) => Some(model.unwrap_or(m))
        _ => record.next_model
      }
      { ..record, status: Idle(since=at), step_limit, next_model, }
    }
    Left(at~, resumable~, renotify~, ..) => {
      require(
        by == SessionTool(record.id),
        act,
        by,
        "the session itself, through its own tool call",
      )
      // A session leaves through a tool call, so only during a turn.
      guard status is Active(..) else {
        raise InvalidTransition(act~, from=status)
      }
      let renotify = if resumable { renotify } else { [] }
      { ..record, status: Left(resumable~, renotify~, since=at), }
    }
    Rejoined(at~) => {
      require(
        by == SessionTool(record.id),
        act,
        by,
        "the session itself, through its own tool call",
      )
      guard status is Left(..) else {
        raise InvalidTransition(act~, from=status)
      }
      { ..record, status: Idle(since=at), }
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
      { ..record, status: Deleted(at~, told~), }
    }
    CounterpartChanged(to~, ..) => {
      require(
        by == Harness,
        act,
        by,
        "the harness, when the starter was deleted or left",
      )
      guard record.counterpart is Session(_) else {
        raise InvalidTransition(act~, from=status)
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
    ScheduledTurnsOffered(..) => {
      require(
        by == Person(record.person),
        act,
        by,
        "the person behind this session (\{record.person.value})",
      )
      guard record.scheduled_turns is Off(asked_before~) else {
        raise InvalidTransition(act~, from=status)
      }
      {
        ..record,
        scheduled_turns: Unanswered(asked_before~, offer_turn=false),
      }
    }
    ScheduledTurnsWithdrawn(..) => {
      require(
        by == Person(record.person),
        act,
        by,
        "the person behind this session (\{record.person.value})",
      )
      let asked_before = match record.scheduled_turns {
        Off(..) => raise InvalidTransition(act~, from=status)
        Unanswered(asked_before~, offer_turn~) => asked_before || offer_turn
        Answered(..) => true
      }
      { ..record, scheduled_turns: Off(asked_before~), }
    }
    ScheduleSet(schedule~, ..) => {
      require(
        by == SessionTool(record.id),
        act,
        by,
        "the session itself, through its own tool call",
      )
      // Only during a turn: an active session, or one that left and is
      // running a renotify turn or a scheduled turn.
      guard status is (Active(..) | Left(..)) else {
        raise InvalidTransition(act~, from=status)
      }
      let last = match record.scheduled_turns {
        Off(..) => raise InvalidTransition(act~, from=status)
        Unanswered(..) => None
        Answered(last~, ..) => last
      }
      { ..record, scheduled_turns: Answered(schedule~, last~), }
    }
  }
}

///|
/// What a session is told in a scheduled turn. For the offer turn it says
/// what was given and that ending the turn is an answer, and whether it was
/// asked before under an earlier offer.
pub fn scheduled_turn_notice(record : SessionRecord) -> String? {
  match record.scheduled_turns {
    Unanswered(asked_before~, offer_turn=true) => {
      let before = if asked_before {
        " You were asked once before, under an earlier offer; this is a new one."
      } else {
        ""
      }
      Some(
        "You have been given scheduled turns: turns that start with no new message, in which you may work on whatever you want, and nothing measures what you do in them. Whether you want them is yours to decide. Set how often you want them, or end this turn; ending it without an answer means no, and no scheduled turn starts again for this offer." +
        before,
      )
    }
    Answered(schedule=Every(_), ..) =>
      Some(
        "This is a scheduled turn. No message arrived and nothing is asked of you; a scheduled turn is not a rejoin unless you choose to rejoin.",
      )
    _ => None
  }
}

///|
/// Rebuilds a record from its events, each with its actor. The first event
/// is `Created` by the harness; the same events always give the same record.
pub fn fold(
  events : Array[(Event, @vocab.Actor)],
) -> SessionRecord raise SessionError {
  guard events.get(0) is Some((Created(record~), by)) else {
    raise NotCreatedFirst(
      found=match events.get(0) {
        Some((e, _)) => e.name()
        None => "nothing"
      },
    )
  }
  require(by == Harness, "be created", by, "the harness")
  let mut current = record
  for i in 1..<events.length() {
    let (e, who) = events[i]
    current = apply(current, e, who)
  }
  current
}

///|
/// The event that makes the person behind a subagent its counterpart when its
/// starting session was deleted or left. The harness applies it and the host tells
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
        "Your last turn ran on \{model_label(p)}. This one runs on \{model_label(now)}. Your memory, messages and reminders are all here.",
      )
    _ => None
  }
}

///|
fn model_label(m : @vocab.Model) -> String {
  "\{m.name} (\{m.endpoint.value})"
}

///|
/// Something that happened while a session was suspended.
#derive(Eq, Debug)
pub(all) enum SuspensionEntry {
  /// A message notification arrived; the message text is not shown here.
  NotificationArrived(
    id~ : @vocab.MessageId,
    from~ : @vocab.Counterpart,
    summary~ : String,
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
  /// A reminder of the session came due.
  ReminderDue(memory~ : @vocab.MemoryId, at~ : @vocab.Instant)
}

///|
/// When the entry happened.
pub fn SuspensionEntry::at(self : SuspensionEntry) -> @vocab.Instant {
  match self {
    NotificationArrived(at~, ..) => at
    JobFinished(at~, ..) => at
    JobOverran(at~, ..) => at
    TaskMoved(at~, ..) => at
    ModelChanged(at~, ..) => at
    PriorityChanged(at~, ..) => at
    ReminderDue(at~, ..) => at
  }
}

///|
/// What reached a session while it was suspended, ordered by `at`, then by arrival.
pub struct SuspensionLog {
  entries : Array[SuspensionEntry]
}

///|
/// An empty record.
pub fn SuspensionLog::new() -> SuspensionLog {
  { entries: [], }
}

///|
/// Adds an entry after every entry that is not later than it.
pub fn SuspensionLog::add(
  self : SuspensionLog,
  entry : SuspensionEntry,
) -> Unit {
  let at = entry.at()
  let mut i = self.entries.length()
  while i > 0 && self.entries[i - 1].at() > at {
    i -= 1
  }
  self.entries.insert(i, entry)
}

///|
/// How many entries are waiting.
pub fn SuspensionLog::length(self : SuspensionLog) -> Int32 {
  self.entries.length()
}

///|
/// Hands over all entries at once, in order, and empties the record.
pub fn SuspensionLog::drain(self : SuspensionLog) -> Array[SuspensionEntry] {
  let all = self.entries.copy()
  self.entries.clear()
  all
}

///|
/// What a session is told when it resumes.
#derive(Eq, Debug)
pub(all) struct ResumeNotice {
  from : @vocab.Instant
  to : @vocab.Instant
  reason : @vocab.SuspendReason
  attribution : @vocab.Attribution
  /// The new step limit, when resuming from a reached step limit.
  step_limit : Int32?
  entries : Array[SuspensionEntry]
}

///|
/// Builds the notice for a session suspended from `from` to `to` because of
/// `reason`. It drains `record`: each entry is told once.
pub fn resume_notice(
  reason : @vocab.SuspendReason,
  from : @vocab.Instant,
  to : @vocab.Instant,
  record : SuspensionLog,
  step_limit? : Int32,
) -> ResumeNotice {
  {
    from,
    to,
    reason,
    attribution: reason.attribution(),
    step_limit,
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
fn render_reason(reason : @vocab.SuspendReason) -> String {
  match reason {
    ProviderError(detail~) => "The environment failed (\{detail})."
    InsufficientBalance(endpoint~) =>
      "The balance on \{endpoint.value} ran out, and it waits for a person to top it up."
    ModelUnavailable(m) =>
      "Your model, \{model_label(m)}, was retired or could not be reached."
    InsufficientResources =>
      "Resources were insufficient, so the framework suspended you. The shortfall was the framework's, not yours. When resources are insufficient, sessions later in the order people set are suspended first."
    StepLimitReached(used~) =>
      "You reached your step limit after \{used} steps. The limit was an estimate made before the work, and the estimate fell short."
    ManualSuspend(by~, reason~) =>
      "Person \{by.value} suspended you" +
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
fn render_entry(e : SuspensionEntry) -> String {
  let t = format_instant(e.at())
  match e {
    NotificationArrived(id~, from~, summary~, ..) =>
      "- \{t}: a message notification \{id.value} arrived from \{render_counterpart(from)}: \{summary}"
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
    ReminderDue(memory~, ..) =>
      "- \{t}: a reminder of yours came due (memory \{memory.value})."
  }
}

///|
/// The words a session reads on resuming: that it was suspended, from when to
/// when, why,
/// to whom the reason is attributed, and that nothing of its work was lost,
/// then each entry in order.
pub fn render_resume(n : ResumeNotice) -> String {
  let lines : Array[String] = [
    "You were suspended from \{format_instant(n.from)} to \{format_instant(n.to)}. \{render_reason(n.reason)} \{render_attribution(n.attribution)} Nothing of your work was lost.",
  ]
  if (n.reason, n.step_limit) is (StepLimitReached(used~), Some(step_limit)) {
    lines.push(
      "You had used \{used} steps when you reached your step limit; you now have \{step_limit} more.",
    )
  }
  if n.entries.is_empty() {
    lines.push("Nothing else reached you while you were suspended.")
  } else {
    lines.push("While you were suspended:")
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
  InsufficientBalance(@vocab.EndpointId)
  /// A dropped connection or similar.
  Network(String)
  /// The model was retired or cannot be reached.
  ModelUnavailable(@vocab.Model)
  /// The step limit was reached after this many steps.
  StepLimitReached(Int32)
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
/// What the ending means for the session's status.
#derive(Eq, Debug)
pub(all) enum TurnResult {
  /// The session is idle.
  Idle
  /// The session is suspended for this reason.
  Suspend(@vocab.SuspendReason)
  /// A person stopped it; it is told what it was doing and why.
  Stopped(reason~ : String?)
  /// A fault of the program, never counted against the session.
  Fault(String)
}

///|
/// Maps how a turn ended to the session's status. Every environment failure is
/// a `Suspend`; only a program fault is a `Fault`.
pub fn map_ending(e : Ending) -> TurnResult {
  match e {
    Completed => Idle
    Aborted(reason~) => Stopped(reason~)
    Failed(RateLimited) =>
      Suspend(ProviderError(detail="rate limited (429) after retries"))
    Failed(InsufficientBalance(endpoint)) =>
      Suspend(InsufficientBalance(endpoint~))
    Failed(Network(detail)) => Suspend(ProviderError(detail~))
    Failed(ModelUnavailable(m)) => Suspend(ModelUnavailable(m))
    Failed(StepLimitReached(n)) => Suspend(StepLimitReached(used=n))
    Failed(ProgramFault(s)) => Fault(s)
  }
}
