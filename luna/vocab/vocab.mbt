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
/// The id of an agent: the sessions that share one identity.
#derive(Eq, Compare, Hash, Debug)
pub(all) struct AgentId {
  value : String
}

///|
/// The id of a session. Issued by the engine; a session never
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
/// The id of a message, shown in its message notification.
#derive(Eq, Compare, Hash, Debug)
pub(all) struct MessageId {
  value : String
}

///|
/// The id of a memory entry (automatic record, note, reminder or context
/// index entry).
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
/// The model a turn ran on; not the agent's identity.
#derive(Eq, Compare, Hash, Debug)
pub(all) struct Model {
  endpoint : EndpointId
  name : String
}

///|
/// Whoever sends the session messages.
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
  /// The environment: rate limits, crashes, insufficient resources, a
  /// balance, a broken tool, an estimate that fell short.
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
/// Why a session is suspended. Every reason but `ManualSuspend` and
/// `StepLimitReached` resumes by itself when it clears.
///
/// As JSON (the session event log writes it) a reason is its name, or
/// `[name, fields]` with ids as plain strings, such as
/// `["ModelUnavailable", {"endpoint": "api.x.io", "model": "m1"}]`.
#derive(Eq, Hash, Debug)
pub(all) enum SuspendReason {
  /// A failure at the provider: a 429 after retries, a 5xx, a dropped
  /// connection or stream, a network failure, a broken toolchain.
  ProviderError(detail~ : String)
  /// The balance on this endpoint ran out (HTTP 402); resumes when a person
  /// tops it up.
  InsufficientBalance(endpoint~ : EndpointId)
  /// Its model was retired or cannot be reached; resumes on that model when
  /// it returns, or on another only by its counterpart's choice.
  ModelUnavailable(Model)
  /// Resources ran short and its priority was lower: the framework's failure.
  InsufficientResources
  /// The turn used all its steps; only an approved act resumes it.
  StepLimitReached(used~ : Int32)
  /// A person suspended it, with their reason if they gave one.
  ManualSuspend(by~ : PersonId, reason~ : String?)
}

///|
pub impl ToJson for SuspendReason with fn to_json(self) {
  match self {
    ProviderError(detail~) =>
      ["ProviderError", { "detail": ToJson::to_json(detail) }]
    InsufficientBalance(endpoint~) =>
      ["InsufficientBalance", { "endpoint": ToJson::to_json(endpoint.value) }]
    ModelUnavailable(m) =>
      [
        "ModelUnavailable",
        {
          "endpoint": ToJson::to_json(m.endpoint.value),
          "model": ToJson::to_json(m.name),
        },
      ]
    InsufficientResources => "InsufficientResources"
    StepLimitReached(used~) =>
      ["StepLimitReached", { "used": ToJson::to_json(used) }]
    ManualSuspend(by~, reason~) => {
      let fields : Map[String, Json] = { "by": ToJson::to_json(by.value) }
      if reason is Some(reason) {
        fields["reason"] = ToJson::to_json(reason)
      }
      ["ManualSuspend", Json::object(fields)]
    }
  }
}

///|
pub impl @json.FromJson for SuspendReason with fn from_json(json, path) {
  match json {
    "InsufficientResources" => InsufficientResources
    ["ProviderError", { "detail": String(detail), .. }] =>
      ProviderError(detail~)
    ["InsufficientBalance", { "endpoint": String(endpoint), .. }] =>
      InsufficientBalance(endpoint={ value: endpoint, })
    [
      "ModelUnavailable",
      { "endpoint": String(endpoint), "model": String(name), .. },
    ] => ModelUnavailable({ endpoint: { value: endpoint, }, name, })
    ["StepLimitReached", { "used": Number(used, ..), .. }] =>
      StepLimitReached(used=used.to_int())
    ["ManualSuspend", { "by": String(by), .. } as fields] =>
      ManualSuspend(
        by={ value: by, },
        reason=match fields {
          { "reason": String(reason), .. } => Some(reason)
          _ => None
        },
      )
    _ => raise path.error("expected a suspend reason")
  }
}

///|
/// Who the reason for a suspension is attributed to.
pub fn SuspendReason::attribution(self : SuspendReason) -> Attribution {
  match self {
    ManualSuspend(..) => Person
    _ => Environment
  }
}

///|
/// Whether the suspension ends by itself when its reason clears.
pub fn SuspendReason::resumes_by_itself(self : SuspendReason) -> Bool {
  match self {
    StepLimitReached(..) | ManualSuspend(..) => false
    _ => true
  }
}

///|
/// A short label for clients: why the session is suspended.
pub fn SuspendReason::label(self : SuspendReason) -> String {
  match self {
    ProviderError(detail~) => detail
    InsufficientBalance(endpoint~) =>
      "insufficient balance on \{endpoint.value}"
    ModelUnavailable(m) => "model \{m.name} (\{m.endpoint.value}) unavailable"
    InsufficientResources => "insufficient resources"
    StepLimitReached(used~) => "step limit reached after \{used} steps"
    ManualSuspend(by~, ..) => "suspended by \{by.value}"
  }
}

///|
/// The shape every error in `luna` explains itself in: the constraint that
/// stopped the act and the next step. No error only reports failure.
pub(open) trait Explain {
  fn constraint(Self) -> String
  fn next_step(Self) -> String
}
