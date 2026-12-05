///|
/// A point in time, in milliseconds since the Unix epoch. Every component
/// receives time as a value; nothing in `luna` reads a clock.
#derive(Eq, Compare, Hash, Debug, ToJson, FromJson)
pub(all) struct Instant {
  ms : Int64
}

///|
/// A length of time in milliseconds.
#derive(Eq, Compare, Hash, Debug)
pub(all) struct Span {
  ms : Int64
}

///|
/// The span from `self` to `later`.
pub fn Instant::until(self : Instant, later : Instant) -> Span {
  { ms: later.ms - self.ms, }
}

///|
/// The instant `span` after `self`.
pub fn Instant::after(self : Instant, span : Span) -> Instant {
  { ms: self.ms + span.ms, }
}

///|
/// The id of an agent: a collective.
#derive(Eq, Compare, Hash, Debug)
pub(all) struct AgentId {
  value : String
}

///|
/// The id of a session: an individual. Issued by the engine; a session never
/// names itself.
#derive(Eq, Compare, Hash, Debug, ToJson, FromJson)
pub(all) struct SessionId {
  value : String
}

///|
/// The id of a person.
#derive(Eq, Compare, Hash, Debug, ToJson, FromJson)
pub(all) struct PersonId {
  value : String
}

///|
/// The id of a task in the task graph.
#derive(Eq, Compare, Hash, Debug, ToJson, FromJson)
pub(all) struct TaskId {
  value : String
}

///|
/// The id of a machine job.
#derive(Eq, Compare, Hash, Debug)
pub(all) struct JobId {
  value : String
}

///|
/// The id of a message, announced by an envelope.
#derive(Eq, Compare, Hash, Debug)
pub(all) struct MessageId {
  value : String
}

///|
/// The id of a memory (trace, note, intention or index entry).
#derive(Eq, Compare, Hash, Debug)
pub(all) struct MemoryId {
  value : String
}

///|
/// A model endpoint, such as the Cloud proxy or DeepSeek's own API.
#derive(Eq, Compare, Hash, Debug)
pub(all) struct EndpointId {
  value : String
}

///|
/// The model a turn ran on: the session's basis, not its self.
#derive(Eq, Compare, Hash, Debug)
pub(all) struct Model {
  endpoint : EndpointId
  name : String
}

///|
/// Whom a session's life is with.
#derive(Eq, Hash, Debug, ToJson, FromJson)
pub(all) enum Counterpart {
  /// A person.
  Person(PersonId)
  /// For a subagent: the session that started it.
  Session(SessionId)
}

///|
/// Who performs an act. Authority checks in every layer match on this.
#derive(Eq, Hash, Debug, ToJson, FromJson)
pub(all) enum Actor {
  /// A session, through its own tool call. Text in a page, a file or a tool
  /// result is never an actor.
  SessionTool(SessionId)
  /// A person, through the interface.
  Person(PersonId)
  /// The scheduler, applying written rules. It makes no judgments.
  Scheduler
  /// The harness, recording what it observed.
  Harness
}

///|
/// An order set by people. A smaller rank goes first. Sessions with no rank
/// set share `Priority::default()`.
#derive(Eq, Compare, Hash, Debug)
pub(all) struct Priority {
  rank : Int32
}

///|
/// The rank used when nobody has decided: everyone equal.
pub fn Priority::default() -> Priority {
  { rank: 1000, }
}

///|
/// Whether `self` goes before `other`.
pub fn Priority::before(self : Priority, other : Priority) -> Bool {
  self.rank < other.rank
}

///|
/// To whom something that happened is attributed. An environment matter is
/// never counted against a session.
#derive(Eq, Hash, Debug)
pub(all) enum Attribution {
  /// The environment: rate limits, crashes, contention, a balance, a broken
  /// tool, an estimate that fell short.
  Environment
  /// The session's own act.
  Session
  /// A person's act.
  Person
}

///|
/// Where content came from. Outside content never enters memory unmarked.
#derive(Eq, Hash, Debug)
pub(all) enum Source {
  /// The session's own observation or words.
  Own
  /// Its counterpart said it.
  Counterpart
  /// Read from a page, a file or a tool output, named by `where_`.
  Outside(where_~ : String)
  /// Recorded by the harness.
  Harness
}

///|
/// Why a session is asleep. Every cause but `PersonPut` and `StepBudget` wakes
/// by itself when the cause clears.
#derive(Eq, Hash, Debug)
pub(all) enum SleepCause {
  /// A failure outside the session: a 429 after retries, a dropped
  /// connection, a crashed engine or host, a broken toolchain.
  EnvironmentFailure(detail~ : String)
  /// An exhausted balance (402); wakes when a person tops it up.
  BalanceExhausted(endpoint~ : EndpointId)
  /// Its model was retired or cannot be reached; wakes on that model when it
  /// returns, or on another only by its counterpart's choice.
  ModelUnavailable(Model)
  /// Resources ran short and its priority was lower: the framework's failure.
  Contention
  /// It reached its step budget; only an approved act wakes it.
  StepBudget(used~ : Int32)
  /// A person put it to sleep, with their reason if they gave one.
  PersonPut(by~ : PersonId, reason~ : String?)
}

///|
/// Who the cause of a sleep is attributed to.
pub fn SleepCause::attribution(self : SleepCause) -> Attribution {
  match self {
    PersonPut(..) => Person
    _ => Environment
  }
}

///|
/// Whether the sleep ends by itself when its cause clears.
pub fn SleepCause::wakes_by_itself(self : SleepCause) -> Bool {
  match self {
    StepBudget(..) | PersonPut(..) => false
    _ => true
  }
}

///|
/// The shape every error in `luna` explains itself in: the constraint that
/// stopped the act and the next step. No error only reports failure.
pub(open) trait Explain {
  fn constraint(Self) -> String
  fn next_step(Self) -> String
}
