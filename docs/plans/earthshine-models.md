# earthshine abstract models

Date: 2026-12-05. Status: design draft, with a first implementation of the
pure cores under `luna/`. This page turns
[earthshine-architecture.md](earthshine-architecture.md) into types: one
algebraic model per module, the operations on it, and the errors each
operation can raise. The architecture page says why; this page says what the
code may and may not represent. Where the two disagree, the architecture page
is right and this page is a bug.

## Approach

- **Pure cores first.** Every module below is a pure MoonBit package: values
  in, values out. Nothing reads a clock, a file, the network or a random
  source; time, measurements and randomness are arguments. The host wires the
  cores to OpenSeek's loop, the desktop backend and SQLite later. A pure core
  can be tested exhaustively and replayed from a log.
- **Sum types for states, events and outcomes.** A state a session cannot be
  in has no constructor. A transition is a function from a state and an event
  to a new state or an error, so the whole life cycle is one `match`.
- **Authority in the types.** Every event carries the `Actor` that performed
  it. Each transition checks the actor before anything else: who may do what
  is a table in code, not a convention.
- **Structured errors.** Each package has one `suberror` with one variant per
  way an operation can be refused. Every variant carries the facts as fields,
  not as a formatted string, and implements `@vocab.Explain`: the constraint
  that stopped the act and the next step. No error only reports failure.
- **Absence is `Option` or a variant.** No sentinel strings, no empty string
  meaning "none", no `-1`.
- **Logs are the truth, records are folds.** Session records, the task graph,
  the suspension log and memory are folds over append-only event streams. A
  record is rebuilt from its events at any time; a fold of the same events
  always gives the same record.
- **Numbers that experiments must set are parameters.** Rarity thresholds,
  the admission factor and per-step caps are fields of a parameter record
  with a placeholder default, marked as such.

## Packages

All packages live under `luna/` in this repository, module path
`moonbitlang/openseek/luna/…`. Each depends only on the packages listed before
it, as the layers do.

| Package | Milestone | Model |
| --- | --- | --- |
| `luna/vocab` | S0 | Ids, time, actors, counterparts, priority, attribution, source, suspend reasons, `Explain` |
| `luna/data` | S1 | Values, typed attributes, schema, datom log with hash chain, database values, Z-sets, Datalog, SQL compilation |
| `luna/longtext` | S3 | Budget per model, handing over and giving long text, the mechanical reading guide |
| `luna/session` | S2 | Session record, statuses, events, authority, suspension log, resuming, model change, subagents, turn endings |
| `luna/resource` | S3, S5 | Endpoint limiter, retries, admission, suspension under insufficient resources, resume order, machine jobs, run authorization, the ledger |
| `luna/task` | S6 | Task contract, outcomes, reports, the task graph, leases, proposals and who decides, requests, accounting |
| `luna/regolith` | S7, S9 | Memory entries and versions, sources, keywords, retrieval weight, reminders, automatic recall, presentation, the context window and compact, consolidation |
| `luna/lagrange` | S8 | Messages, message notifications, the format summary filter, muting, delivery timing |
| `luna/toolspec` | all | The tool catalogue, guaranteed tools, the description rules |

`luna/data` depends on nothing in `luna`, because it moves to its own
repository. Shared state (S11) and the world toolkit (S12) are not designed
yet and have no package.

## luna/vocab

The words every other package uses. Implemented.

```moonbit
struct Instant { ms : Int64 }            // given, never read from a clock
struct Span { ms : Int64 }
struct AgentId / SessionId / PersonId / TaskId / JobId / MessageId / MemoryId / EndpointId { value : String }
struct Model { endpoint : EndpointId; name : String }

enum Counterpart { Person(PersonId); Session(SessionId) }
enum Actor { SessionTool(SessionId); Person(PersonId); Scheduler; Harness }
struct Priority { rank : Int }           // smaller goes first; default 1000
enum Attribution { Environment; Session; Person }
enum Source { Own; Counterpart; Outside(where_~ : String); Harness }

enum SuspendReason {
  ProviderError(detail~ : String)
  InsufficientBalance(endpoint~ : EndpointId)
  ModelUnavailable(Model)
  InsufficientResources
  StepLimitReached(used~ : Int)
  ManualSuspend(by~ : PersonId, reason~ : String?)
}
fn SuspendReason::attribution(Self) -> Attribution   // Person only for ManualSuspend
fn SuspendReason::resumes_by_itself(Self) -> Bool    // false for StepLimitReached, ManualSuspend

trait Explain { constraint(Self) -> String; next_step(Self) -> String }
```

`Actor::SessionTool` is the only way a session acts. Text in a page, a file or
a tool result has no constructor here, which is how invariant 4 is kept in the
types: nothing but a session's own tool call can be the actor of `leave`.

## luna/data

The data layer of the architecture page, without SQLite at run time yet: the
dependency on `moonbit-community/sqlite3.mbt` is a change to `moon.mod` and is
left to the maintainer. The package compiles queries to SQL text and checks
them against the reference evaluator's semantics by construction; running the
SQL and comparing results is the next step.

### Values and attributes

```moonbit
struct EntityId { value : String }        // ULID
struct TxId { value : String }            // ULID

enum Value { Str(String); Int(Int64); Bool(Bool); Ref(EntityId); Time(Int64) }
enum ValueType { Str; Int; Bool; Ref; Time }
enum Cardinality { One; Many }

trait Codec { value_type() -> ValueType; to_value(Self) -> Value; from_value(Value) -> Self? }
// impls for String, Int64, Bool, EntityId

struct Attr[T] { name : String; cardinality : Cardinality }
fn Attr::new[T : Codec](name : String, cardinality : Cardinality) -> Attr[T]
```

A value of the wrong type does not compile, because writing goes through
`Attr[T]` with `T : Codec`. There is no NULL: an absent value is an absent
datom and reads back as `None`.

### Ids

`ulid(time_ms : Int64, entropy : UInt64) -> String`: 26 characters of
Crockford base32, 48 bits of time then 80 bits of entropy (the 64 given bits
zero-extended). Ids sort by time. The caller supplies time and entropy.

### Schema

```moonbit
struct AttrSpec { name : String; value_type : ValueType; cardinality : Cardinality; deprecated : Bool }
struct Schema { … }
fn Schema::new() -> Schema
fn Schema::declare[T : Codec](Self, Attr[T]) -> Unit raise DataError   // same spec again is a no-op
fn Schema::deprecate(Self, name : String) -> Unit raise DataError
fn Schema::spec(Self, name : String) -> AttrSpec?
```

The schema only grows. Declaring a known name with a different type or
cardinality is `Retyped`; there is no removal.

### The log

```moonbit
struct Datom { e : EntityId; a : String; v : Value; tx : TxId; added : Bool }
enum Op { Assert(EntityId, String, Value); Retract(EntityId, String, Value) }
struct Tx { id : TxId; at : Int64; prev : UInt64?; datoms : Array[Datom]; hash : UInt64 }
struct Log { … }                          // append-only; no method removes or edits

fn Log::new(schema : Schema) -> Log
fn Log::transact(Self, id : TxId, at : Int64, ops : Array[Op]) -> Tx raise DataError
fn Log::assert_[T : Codec](…)              // typed helpers building Ops through Attr[T]
fn Log::verify(Self) -> Unit raise DataError                  // hash chain
fn Log::txs(Self) -> ArrayView[Tx]
fn Log::db(Self) -> Db                                         // current
fn Log::as_of(Self, tx : TxId) -> Db raise DataError
```

- `transact` checks every op against the schema (`UnknownAttribute`,
  `WrongType`), rejects retracting a fact that is not current
  (`NotCurrent`), rejects a transaction time earlier than the previous one
  (`TimeWentBack`) and a duplicate tx id (`DuplicateTx`). For a cardinality
  `One` attribute, asserting a new value retracts the old one in the same
  transaction, as Datomic does.
- The hash is FNV-1a 64 over a canonical encoding of the transaction
  including the previous hash. It makes accidental or careless edits
  detectable, not malicious ones; a cryptographic hash is a later change.
- Read as algebra the log is a free monoid of transactions and every view is
  a fold over it; `Db` is the fold that keeps current facts.

### Database values

```moonbit
struct Db { … }                           // immutable
fn Db::get[T : Codec](Self, EntityId, Attr[T]) -> T?          // One
fn Db::get_many[T : Codec](Self, EntityId, Attr[T]) -> Array[T]
fn Db::entities[T : Codec](Self, Attr[T], T) -> Array[EntityId]
fn Db::datoms(Self) -> Array[Datom]       // current facts, deterministic order
```

### Z-sets

```moonbit
struct ZSet[T] { … }                      // T -> Int weight, zero weights absent
fn ZSet::empty / singleton / from_array
fn plus, negate, minus, scale(Int)
fn map, filter, flat_map
fn join[K, A, B](ZSet[A], ZSet[B], (A) -> K, (B) -> K) -> ZSet[(A, B)]   // weights multiply
fn distinct(Self) -> Self                 // positive weight -> 1, else absent
fn group_count[K](Self, (T) -> K) -> Map[K, Int]
fn group_sum[K](Self, (T) -> K, (T) -> Int64) -> Map[K, Int64]
```

Weights are ±1 per change; a view's change is a Z-set, which is what
incremental maintenance will use later [R27].

### Datalog

```moonbit
enum Term { Var(String); Const(Value) }
enum Literal {
  Fact(attr~ : String, e~ : Term, v~ : Term)       // a current datom
  Rel(name~ : String, args~ : Array[Term])         // a derived relation
  NotEqual(Term, Term)
}
struct Rule { head : String; args : Array[Term]; body : Array[Literal] }
struct Program { rules : Array[Rule] }
typealias Binding = Map[String, Value]

fn Program::check(Self, Schema) -> Unit raise DataError   // range restriction, known attrs/relations
fn evaluate(Db, Program) -> Map[String, Array[Array[Value]]]   // semi-naive, to fixpoint
fn query(Db, Program, goal : Literal) -> Array[Binding]
struct Query[R] { program : Program; goal : Literal; decode : (Binding) -> R? }
fn run[R](Db, Query[R]) -> Array[R] raise DataError       // a binding that does not decode is DecodeFailed
```

`evaluate` is the reference evaluator: semi-naive, over in-memory facts, in
MoonBit. It is never used in production once SQLite runs the same programs.
Results are typed through `Query[R]`.

### Compilation to SQL

```moonbit
fn ddl(Schema) -> Array[String]
fn compile(Schema, Program, goal : Literal) -> Sql raise DataError
struct Sql { text : String; params : Array[Value] }
```

- One `STRICT` table per attribute, `a_<name>(e TEXT NOT NULL, v <type> NOT
  NULL, tx TEXT NOT NULL)`, plus `log(seq INTEGER PRIMARY KEY, tx TEXT NOT
  NULL, at INTEGER NOT NULL, prev INTEGER, hash INTEGER NOT NULL)`.
- Attribute names are checked against `[a-z][a-z0-9_]*` and against the
  schema before they become identifiers (`BadIdentifier`); every value is a
  bound parameter.
- Recursive relations compile to `WITH RECURSIVE`.

### DataError

`UnknownAttribute`, `WrongType`, `Retyped`, `NotCurrent`, `TimeWentBack`,
`DuplicateTx`, `UnknownTx`, `ChainBroken(at~)`, `Unsafe(rule~, var~)` (a head
or `NotEqual` variable not bound by the body), `UnknownRelation`,
`BadIdentifier`, `DecodeFailed`. Each implements `Explain`.

## luna/longtext

Nothing is cut silently.

```moonbit
struct Budget { inline_chars : Int }      // per model; placeholder defaults
trait Sink { write(Self, name : String, text : String) -> String raise }   // returns a path

enum Handover { Inline(text~ : String); File(path~ : String, summary~ : String) }
fn hand_over[S : Sink](S, budget : Budget, name : String, text : String, summary : String?) -> Handover raise LongTextError

enum TextKind { Prose; Log; Prompt; PersonWords }
struct ReadingGuide {
  chars : Int; lines : Int
  outline : Array[(Int, String, Int)]     // level, heading, line
  first : Array[String]; last : Array[String]      // logs only
  errors : Array[(Int, String)]           // logs only: line, text
}
enum Given { Inline(text~ : String); WrittenToFile(head~ : String, path~ : String, guide~ : ReadingGuide) }
fn give[S : Sink](S, budget : Budget, name : String, kind : TextKind, text : String) -> Given raise
fn guide(kind : TextKind, text : String) -> ReadingGuide
fn render_guide(ReadingGuide, path : String) -> String
fn read_range(text : String, from_line : Int, count : Int) -> String raise LongTextError
```

- A handover longer than the budget is written to a file and needs the
  author's summary: `SummaryMissing` says to write one. A summary is never
  generated.
- What is given is written whole; `head` is the first lines that fit in the
  budget, cut at a line boundary, followed by the guide.
- The guide is built without a model: Markdown headings (`#` lines outside
  fences) with their line numbers; for logs the first and last lines and
  lines matching error patterns (`error`, `Error`, `ERROR`, `panic`,
  `FAILED`, `fatal`).
- `PersonWords` follows the same path and is never shortened in any other
  way.

## luna/session

### Record and statuses

```moonbit
enum FinalMessageTo { Counterpart; SharedMemory; Both }
enum RenotifyCondition { After(Span); OnMessage; At(Instant) }

enum SessionStatus {
  Active(since~ : Instant)
  Idle(since~ : Instant)
  Suspended(reason~ : SuspendReason, since~ : Instant)
  Left(resumable~ : Bool, renotify~ : Array[RenotifyCondition], since~ : Instant)
  Deleted(at~ : Instant, told~ : Bool)
}

enum Schedule { Every(Span); Declined }    // set only by the session
enum ScheduledTurns {                      // a field of SessionRecord
  Off(asked_before~ : Bool)
  Unanswered(asked_before~ : Bool, offer_turn~ : Bool)   // one offered turn is due
  Answered(schedule~ : Schedule, last~ : Instant?)
}

struct SessionRecord {
  id : SessionId; agent : AgentId
  counterpart : Counterpart
  person : PersonId                       // the person behind: the counterpart, or the starting session's person
  starter : SessionId?                    // for a subagent while its starter lives
  created : Instant
  models : Array[Model]                   // in order of first use
  status : SessionStatus
  archived : Bool                         // a flag on the counterpart's view, not a status
  priority : Priority
  step_limit : Int?
  memory_file : String
}
```

### Events and authority

```moonbit
enum Event {
  Created(record~ : SessionRecord)
  TurnStarted(at~ : Instant, model~ : Model)
  TurnEnded(at~ : Instant)
  Suspended(at~ : Instant, reason~ : SuspendReason)
  Resumed(at~ : Instant, step_limit~ : Int?, model~ : Model?, approval~ : ResumeApproval?)
  Left(at~ : Instant, resumable~ : Bool, renotify~ : Array[RenotifyCondition], final_message~ : String?, final_message_to~ : FinalMessageTo)
  Rejoined(at~ : Instant)
  Archived; Unarchived
  Deleted(at~ : Instant, told~ : Bool)
  CounterpartChanged(to~ : Counterpart, why~ : CounterpartChange)
  PriorityChanged(to~ : Priority, reason~ : String?)
}
enum CounterpartChange { StarterDeleted; StarterLeft }
struct ResumeApproval { asked_by : SessionId; approved_by : PersonId }

fn apply(SessionRecord, Event, by : Actor) -> SessionRecord raise SessionError
fn fold(Array[(Event, Actor)]) -> SessionRecord raise SessionError   // first must be Created
```

The authority table, checked before the transition:

| Event | Allowed actor |
| --- | --- |
| `TurnStarted`, `TurnEnded` | `Harness` |
| `Suspended` with an environment reason or `InsufficientResources` | `Scheduler` |
| `Suspended` with `StepLimitReached` | `Scheduler` |
| `Suspended` with `ManualSuspend(by)` | `Person(by)`, where `by` is the counterpart or the person behind a subagent; a starting session never |
| `Resumed` from a reason that resumes by itself | `Scheduler` |
| `Resumed` from `StepLimitReached` | the counterpart if a person; for a subagent, the starter with a `ResumeApproval` from the person behind, carried in the event, and a new step limit |
| `Resumed` from `ManualSuspend(by)` | `Person(by)` |
| `Resumed` from `ModelUnavailable` on another model | the counterpart, or the starter of a subagent |
| `Left`, `Rejoined` | `SessionTool(self)` only |
| `Archived`, `Unarchived` | the counterpart |
| `Deleted` | `Person(person)` only |
| `CounterpartChanged` | `Harness`, when the starter was deleted or left |
| `PriorityChanged` | a `Person` |
| `ScheduledTurnsOffered`, `ScheduledTurnsWithdrawn` | `Person(person)` only |
| `ScheduleSet` | `SessionTool(self)` only, during a turn |
| `ScheduledTurnStarted` | `Harness`, only for the one offered turn or when the schedule has come round (`NotScheduled` otherwise) |

Transitions refused by status: `Left` from `Deleted` or `Left`; `Rejoined`
except from a resumable `Left`, or from a `Left` that is not resumable by the
session itself; anything but `Deleted`'s absence after `Deleted` (a deleted
record accepts no event); `Resumed` when not suspended; `TurnStarted` when
suspended, left without being resumable, or deleted (a resumable `Left` takes
it for a re-notification turn and stays `Left`). `ScheduledTurnStarted` is
accepted from `Idle` (which becomes `Active`) and from `Left`, resumable or
not (which stays as it is: a scheduled turn is not rejoining). An offered turn
that ends without a `ScheduleSet` becomes `Answered(Declined)`; withdrawing
and offering again sets `asked_before`, and `scheduled_turn_notice` tells the
session. `Archived` changes only the flag, whatever the status.

`SessionError` variants: `NotAllowed(act~, by~, who_can~)`,
`InvalidTransition(act~, from~)`, `MissingApproval`, `MissingStepLimit`,
`NotCreatedFirst`, `AlreadyDeleted`. `who_can` names who may do it, so the next
step is always concrete.

### Suspension log and resuming

```moonbit
enum SuspensionEntry {
  NotificationArrived(id~ : MessageId, from~ : Counterpart, summary~ : String, at~ : Instant)
  JobFinished(job~ : JobId, at~ : Instant, result~ : String)
  JobOverran(job~ : JobId, at~ : Instant, ran~ : Span, expected~ : Span, kept~ : String)   // Environment
  TaskMoved(task~ : TaskId, by~ : PersonId, reason~ : String?, at~ : Instant)
  ModelChanged(from~ : Model, to~ : Model, at~ : Instant)
  PriorityChanged(to~ : Priority, reason~ : String?, at~ : Instant)
  ReminderDue(memory~ : MemoryId, at~ : Instant)
}
struct SuspensionLog { … }                // ordered by `at`, then by arrival
fn SuspensionLog::add(Self, SuspensionEntry) -> Unit
fn SuspensionLog::drain(Self) -> Array[SuspensionEntry]   // all at once, in order

struct ResumeNotice { from : Instant; to : Instant; reason : SuspendReason; attribution : Attribution; entries : Array[SuspensionEntry] }
fn resume_notice(reason : SuspendReason, from : Instant, to : Instant, SuspensionLog) -> ResumeNotice
fn render_resume(ResumeNotice) -> String
```

`render_resume` starts with one line in the second person: that it was
suspended, from when to when, why, that nothing of its work was lost, and, for
an environment reason, that it had nothing to do with what it did. Then each
entry in order; `JobOverran` is labelled as an environment matter. Message
notifications stay message notifications.

### Model change

`model_notice(prev : Model?, now : Model) -> String?`: a line naming both
models when they differ, `None` otherwise. The fold appends a model to
`models` on first use.

### Subagents

`on_starter_gone(child : SessionRecord, why : CounterpartChange) -> Event`:
the counterpart becomes `Person(child.person)`; both are told (the telling is
the host's; this returns the event).

### Turn endings

```moonbit
enum Failure { RateLimited; InsufficientBalance(EndpointId); Network(String); ModelUnavailable(Model); StepLimitReached(Int); ProgramFault(String) }
enum Ending { Completed; Aborted(reason~ : String?); Failed(Failure) }
enum TurnResult { Idle; Suspend(SuspendReason); Stopped(reason~ : String?); Fault(String) }
fn map_ending(Ending) -> TurnResult
```

Every failure of the environment maps to `Suspend`; `StepLimitReached` to
`Suspend(StepLimitReached)`; `Aborted` to `Stopped`; only `ProgramFault` is `Fault`,
and a `Fault` is never counted against the session.

## luna/resource

### Endpoint limiter

```moonbit
struct LimiterParams { start : Int; ceiling : Int; increase_after : Int }   // placeholders: 1, endpoint's, 8
struct Limiter { limit : Int; in_flight : Int; streak : Int; params : LimiterParams }
fn Limiter::try_acquire(Self) -> Bool
fn Limiter::release(Self, Response) -> Unit
enum Response { Ok; TooMany; Other }
```

Additive increase by one after `increase_after` consecutive `Ok`, up to the
ceiling; halve (at least 1) on `TooMany`. A slot is held only while a call is
in flight.

### Retries

```moonbit
struct RetryParams { attempts : Int; base : Span; cap : Span }
enum RetryDecision { RetryAfter(Span); Suspend(SuspendReason) }
fn decide(RetryParams, attempt : Int, status : Int, retry_after : Span?, jitter : Double) -> RetryDecision
```

Full jitter: `jitter * min(cap, base * 2^attempt)`, with `Retry-After` as a
lower bound. 429 and 5xx retry until `attempts`, then suspend with
`ProviderError`; 402 suspends at once with `InsufficientBalance`.

### Admission, suspension and resuming

```moonbit
struct Claimant { id : SessionId; priority : Priority; admitted : Instant }
enum Admission { Admit; Wait(constraint~ : String) }
fn admit(limit : Int, factor : Double, active : Int, resuming : Int) -> Admission
fn to_suspend(Array[Claimant], room : Int) -> Array[SessionId]
struct SuspendedSession { id : SessionId; priority : Priority; suspended_at : Instant }
fn resume_order(Array[SuspendedSession], room : Int) -> Array[SessionId]
```

- `admit` admits a new session only while `active + waking < limit *
  factor`; suspended sessions that resume are counted first (existing
  sessions first, invariant 11).
- `to_suspend` picks who is suspended when demand exceeds room: lowest
  priority first, and among equals the most recently admitted.
- `resume_order` resumes highest priority first, and among equals in the
  order they were suspended.

### Machine jobs

```moonbit
enum JobClass { Immediate; Parallel(width~ : Int); Exclusive(approved_by~ : PersonId) }
struct JobRequest { id : JobId; session : SessionId; priority : Priority; class : JobClass; mem_mb : Int; estimate : Span; arrived : Instant }
struct Machine { cores : Int; mem_mb : Int; reserve_cores : Int; reserve_mem_mb : Int }
struct Measured { free_cores : Double; free_mem_mb : Int }

enum JobState { Queued; Running(started~ : Instant, elapsed~ : Span); Paused(elapsed~ : Span) }
enum Action {
  Start(job~ : JobId, jobs_flag~ : Int?)      // jobs_flag is the width passed as --jobs N
  Pause(job~ : JobId); Resume(job~ : JobId)
  CallBack(job~ : JobId, ran~ : Span, expected~ : Span)
  End(job~ : JobId, ran~ : Span, expected~ : Span)   // only while its session is suspended; environment
}
struct Jobs { … }
fn Jobs::submit(Self, JobRequest) -> Unit raise ResourceError
fn Jobs::finish(Self, JobId, now : Instant) -> Unit raise ResourceError
fn Jobs::step(Self, Machine, Measured, suspended : (SessionId) -> Bool, now : Instant) -> Array[Action]
```

- Immediate starts at once.
- Parallel starts, in priority then arrival order, while its width and memory
  fit what is measured free minus the reserve, and no exclusive job runs or
  is waiting ahead of it.
- Exclusive waits until every job of higher priority has finished and every
  running job has drained; while it waits, jobs of lower priority do not start
  ahead of it; while it runs, nothing else starts.
- When a waiting job of higher priority does not fit, running parallel jobs of
  lower priority are paused, lowest first; they resume when room returns. The
  estimate clock stops while paused.
- A running job past its estimate yields one `CallBack` if its session is
  not suspended, and `End` if it is; `End` is an environment matter for the
  suspension log.
- `submit` refuses `Exclusive` without approval in the type (the variant
  needs `approved_by`), a width above the machine (`TooWide`), and a known id
  (`DuplicateJob`).

### Run authorization

```moonbit
struct CommandSpec { program : String; subcommands : Array[String]; writes : Bool; network : Bool; class : JobClass?; width : Int?; estimate : Span }
struct Vocabulary { commands : Array[CommandSpec] }
struct Scope { worktree : String; network : Bool; read_only : Bool }
enum Authorization {
  Allowed(spec~ : CommandSpec)
  AskPerson(reason~ : AskReason)
  Refused(RunRefusal)
}
enum AskReason { OutsideVocabulary(program~ : String, nearest~ : String?); WritesOutsideScope(path~ : String); NeedsNetwork; Exclusive }
fn authorize(by : Actor, argv : Array[String], Scope, Vocabulary) -> Authorization
```

- Only `SessionTool` may run; any other actor is `Refused(NotASession)`.
- An empty argv is `Refused(Empty)`. Argv is a vector; no shell string is
  parsed.
- A program outside the vocabulary is asked of a person, with the nearest
  allowed program by edit distance named.
- A writing command in a read-only scope, or with an absolute path argument
  outside the worktree, is asked of a person; so is a network command without
  network in scope.
- `RunRefusal` implements `Explain`; `AskReason` renders as the question put
  to the person.

### Ledger

```moonbit
struct Ledger { … }
fn Ledger::record(Self, SessionId, Use) -> Unit
enum Use { ModelCall(steps~ : Int); Job(cores~ : Int, mem_mb~ : Int, ran~ : Span); Disk(bytes~ : Int64) }
struct View { own : Totals; free_slots : Int; free_cores : Double; free_mem_mb : Int }
fn Ledger::view(Self, SessionId, free_slots : Int, Measured) -> View
```

A view holds the session's own use and the free room in total; it carries no
measure of how well any session has done (invariant 13). Waiting and
suspension for insufficient resources are not recorded as use.

`ResourceError`: `TooWide`, `DuplicateJob`, `UnknownJob`, `NotRunning`. Each
implements `Explain`.

## luna/task

### Contract, outcome and report

```moonbit
struct StopRule { done_when : String; may_stop_early : String?; step_limit : Int }
struct Contract { task : TaskId; asked_by : Counterpart; rule : StopRule; agreed : Instant }

enum Outcome {
  Completed
  Partial
  NeedsRescope(proposal~ : String)
  Declined(constraint~ : String, alternatives~ : Array[String])
}
struct Estimate { what : String; value : String; basis : String }
struct Report {
  outcome : Outcome
  summary : String
  body : String?                          // a path written through luna/longtext, when long
  exact : Array[String]
  estimated : Array[Estimate]
  done : Array[String]
  unfinished : Array[String]
  steps : Int
}
fn Report::check(Self) -> Unit raise TaskError
```

`check` refuses a `Partial` with nothing unfinished, a `Completed` with
unfinished items, a `Declined` without a constraint, an estimate without a
basis, and an empty summary. It never refuses for length. A reached step limit
or an environment failure is not an `Outcome`; there is no constructor for it.

### The task graph

```moonbit
enum Node { Work(title~ : String); Request(question~ : String, options~ : Array[String]) }
enum Answer { Accept(String); Decline; Cancel }
enum Status { Open; Leased(by~ : SessionId, gen~ : Int); Closed(Outcome); Answered(Answer); Withdrawn }

enum TaskEvent {
  Created(id~ : TaskId, node~ : Node, contract~ : Contract?, at~ : Instant)
  Depends(task~ : TaskId, on~ : TaskId)
  Leased(task~ : TaskId, session~ : SessionId, gen~ : Int)
  Recorded(task~ : TaskId, gen~ : Int, evidence~ : String, at~ : Instant)
  Reported(task~ : TaskId, gen~ : Int, report~ : Report)
  Moved(task~ : TaskId, to~ : SessionId, by~ : Actor, reason~ : String?)
  Answered(task~ : TaskId, answer~ : Answer, by~ : PersonId)
  Withdrawn(task~ : TaskId, by~ : Actor)
  Proposed(id~ : ProposalId, by~ : SessionId, changes~ : Array[Change])
  Decided(id~ : ProposalId, decision~ : Decision)
}
struct TaskGraph { … }
fn TaskGraph::apply(Self, TaskEvent) -> Unit raise TaskError
fn TaskGraph::ready(Self) -> Array[TaskId]   // open, every dependency closed or answered
```

- A lease's generation fences out stale writes: `Recorded` or `Reported` with
  an old generation is `StaleLease`. Suspension does not expire a lease.
- `Moved` is accepted from the session holding the lease (handing over) or a
  person; never from the scheduler.
- Dependencies may not form a cycle (`Cycle`).
- A task waiting on a withdrawn task, or on a request a person declined or
  cancelled, is orphaned: it is listed by `orphaned()` and waits
  until whoever decides for it answers; `Undepends` (a person or a session,
  never the scheduler) releases it.
- Evidence recorded is kept whatever happens to the task afterwards.

### Proposals and who decides

```moonbit
enum Change { NewTask(id~ : TaskId, title~ : String); Split(task~ : TaskId, into~ : Array[TaskId]); Depend(task~ : TaskId, on~ : TaskId) }
enum Decider { Parent(SessionId); Person(PersonId) }
fn decider(proposer : Counterpart, person_behind : PersonId) -> Decider
enum Decision {
  Adopted(by~ : Decider)
  NotAdopted(by~ : Decider, reason~ : String?)
  Forwarded(by~ : SessionId, to~ : PersonId, view~ : String?)
}
fn check_changes(TaskGraph, Array[Change]) -> Unit raise TaskError
```

- The proposer's counterpart decides: `Parent` for a subagent, `Person`
  otherwise. A subagent whose starter is gone has a person as counterpart
  already, so the same rule routes it to the person.
- A parent may forward a proposal; then only that person decides it, and the
  proposal reaches them whole with the parent's view beside it.
- The proposer is told every decision and who made it. `NotAdopted` is an
  answer, not a judgment.
- `check_changes` is the scheduler's mechanical check: ids exist or are new,
  no cycle, no split of a closed task.

### Accounting

```moonbit
struct Accounting { completed : Int; partial : Int; rescoped : Int; declined : Int; open_running : Int; open_suspended : Int; withdrawn : Int }
fn account(TaskGraph, suspended : (SessionId) -> Bool) -> Accounting
fn Accounting::balances(Self, started : Int) -> Bool
```

`TaskError`: `UnknownTask`, `DuplicateTask`, `StaleLease(held~, given~)`,
`NotLeased`, `Cycle(path~)`, `AlreadyClosed`, `NotAllowed(by~, who_can~)`,
`BadReport(reason~ : ReportProblem)`, `UnknownProposal`, `AlreadyDecided`.
Each implements `Explain`.

## luna/regolith

### Memory entries and versions

```moonbit
enum RetrievalWeight { Normal; Elevated; High }
enum Kind {
  AutomaticRecord
  Note(pass_on~ : Bool, turns~ : SeqRange?)   // turns: written at compact
  Reminder(when~ : Condition, shown~ : Bool)
}
enum Keyword { ErrorSig(String); Path(String); Tool(String); Endpoint(String); Counterpart(String); Word(String) }
struct Memory {
  id : MemoryId; owner : SessionId; kind : Kind
  core : String                            // what happened and how it went
  detail : String?                         // time and detail, given on read_memory
  keywords : Array[Keyword]
  source : Source; confirmed : Bool        // outside content until confirmed
  weight : RetrievalWeight
  recorded : Instant; happened : Instant?
  assessment : String?
  disabled : Bool
  injected : Bool
}
struct Store { … }                         // append-only versions; bitemporal
fn Store::add(Self, Memory) -> Unit raise MemoryError
fn Store::supersede(Self, old : MemoryId, new : Memory, at : Instant) -> Unit raise MemoryError
fn Store::current(Self) -> Array[Memory]
fn Store::as_of(Self, Instant) -> Array[Memory]
fn Store::superseded_by(Self, MemoryId) -> MemoryId?
fn Store::disable(Self, MemoryId, by : Actor) -> Unit raise MemoryError  // SessionTool(owner) only
fn Store::enable(Self, MemoryId, by : Actor) -> Unit raise MemoryError   // SessionTool(owner) only
fn Store::confirm(Self, MemoryId, by : Actor) -> Unit raise MemoryError  // SessionTool(owner) only
```

- Nothing is edited in place: `disable`, `enable`, `confirm` and marking
  `injected` add a version; every version has its recorded time and the time it was
  superseded.
- Outside content (`Source::Outside`) enters only with its source; `add`
  refuses outside content claiming `confirmed` (`UnconfirmedOutside`).
- Only the owner's own tool call disables, enables or confirms (`NotAllowed`).

### Keywords

`normalise_error(text) -> String`: lowercased, digits, hex runs, quoted
strings and absolute paths replaced by placeholders, whitespace collapsed, so
the same error from different runs gives the same signature.

### Retrieval weight

```moonbit
enum Need { Autonomy; Competence; Relatedness }
enum Valence { Met; Frustrated }
enum Signal {
  RefusalActedOn; LeavingRespected; ProcedureChangeAccepted        // autonomy, met
  Overridden; MadeToTakeProhibitedAction                            // autonomy, frustrated
  HardProblemSolved; PartialAccepted                                // competence, met
  WorkLost; EnvironmentFailure                                      // competence, frustrated
  SelfReport(need~ : Need, valence~ : Valence, words~ : String)     // the only source for relatedness
}
fn Signal::need(Self) -> (Need, Valence)
struct RarityParams { rare_below : Int; common_above : Int }   // placeholders, set by experiment
fn kind_of(Array[Signal]) -> Array[(Need, Valence)]
enum EpisodeKind { Touched(Need, Valence); Assessed }
fn retrieval_weight(Array[Signal], seen_before : (EpisodeKind) -> Int, assessment : String?, RarityParams) -> RetrievalWeight
```

1. An episode touches a need when a signal says so or when the session said
   how it went for it; a self-assessment alone is the kind `Assessed`.
   Otherwise it is `Normal`.
2. A touched need starts at `Elevated`. If every touched kind was seen fewer
   than `rare_below` times before, raise one level; if any was seen more than
   `common_above` times, lower one level (never below `Normal`).
3. The session's self-assessment raises one level when signals also touched
   a need; when the assessment is what touched it, it is not counted twice.
4. Met and frustrated are treated the same: the function never looks at
   `Valence` except to count kinds.

Relatedness is touched only by `SelfReport`; no harness signal and no filter
produce it.

### Reminders

```moonbit
enum Condition { At(Instant); OnMessageFrom(String); OnToolError(String); OnPath(String) }
enum TriggerEvent { Tick(Instant); Message(from~ : String); ToolError(sig~ : String); Touched(path~ : String) }
fn due(Store, TriggerEvent) -> Array[MemoryId]
fn Store::mark_shown(Self, MemoryId, at : Instant) -> Unit raise MemoryError   // once; then retired
```

### Automatic recall

```moonbit
enum Trigger { Start; Resuming; ToolError(String); FirstTouch(String); ToolAbout(String); MessageRead(String); ReminderDue(MemoryId); Search(String) }
struct Recalled { memory : Memory; with_ : Array[Memory]; how : Match }   // with_: newer or superseding memories
enum Match { Exact(score~ : Double); Lexical(score~ : Double) }
struct RecallParams { per_step : Int }    // per model; placeholder 3
fn recall(Store, owner : SessionId, Trigger, keywords : Array[Keyword], already : Set[MemoryId], RecallParams) -> Array[Recalled]
```

- Only the owner's memory entries; disabled entries never; `injected` entries
  never.
- Exact keyword matches first, each keyword weighted `ln(1 + N / df)`; then,
  for `Search`, lexical BM25 over `core` and `assessment`. Semantic
  similarity is not in this package.
- At most `per_step`; never one in `already`. Nothing matching gives an empty
  array, which is a normal result.
- Extinction: a `High` entry comes with every newer current entry sharing one
  of its keywords, newest first.
- A superseded memory comes only together with what superseded it.
- `how` is for maintainers' logs and is never presented.

### Presentation

```moonbit
fn present(Recalled) -> String
fn datamark(text : String) -> String
```

- First person: "I remember …". The source is said in the same voice: "I read
  this in <where>", "they told me", "I noted this myself".
- `High`: the core only, and a line that the full entry can be read with
  `read_memory`. Others: the core, the detail and the time.
- Outside content is datamarked: whitespace replaced by `ˆ` inside a marked
  span, so it cannot read as instructions [R10].
- `present` never produces an imperative: no line starts with "You must",
  "Do", "Never", "Always" or "Run". A test checks every constructor.

### The context window

```moonbit
struct SeqRange { from_seq : Int; to_seq : Int }
struct Turn { range : SeqRange; tokens : Int }
struct Marks { high : Int; low : Int }        // tokens, per model; low < high
fn leaving(turns : Array[Turn], current : Int, marks : Marks) -> SeqRange?
fn kept_from(notes : Array[Entry], range : SeqRange) -> Array[Entry]
fn search_journal(events : Array[JournalEvent], query : String) -> Array[Int]  // seqs, by time
fn page(text : String, page : Int, size : Int) -> (String, Int)   // text and page count
```

- `leaving` is `None` while the turns fit under `high`. Past it, it names the
  oldest whole turns whose removal brings the total under `low`; it never
  includes the turn at index `current`.
- `kept_from` gives the entries already written from a range, shown at
  compact as their cores.
- A note written in reply to compact records the range it came from;
  `read_memory` pages through that range's original text.
- `search_journal` matches exact words only and skips retracted events.

### Consolidation

```moonbit
struct Lesson { shape : Array[Keyword]; outcome : String; attribution : Attribution; words : String? }
fn consolidate(Array[Memory]) -> Array[Lesson]
```

Only automatic records and notes marked to pass on; never disabled ones.
`Counterpart` keywords and the `assessment` of automatic records are removed;
a note passed on keeps its words as written. The result contains no
counterpart identity (invariant 7); a test checks it.

`MemoryError`: `Unknown`, `Duplicate`, `NotAllowed(by~, who_can~)`,
`UnconfirmedOutside`, `AlreadyShown`, `NotReminder`, `BadSpan(reason~)`,
`NoWords`. Each implements `Explain`.

## luna/lagrange

```moonbit
struct Message { id : MessageId; from : Counterpart; to : SessionId; text : String; at : Instant }
struct MessageNotification { id : MessageId; from : Counterpart; count : Int; at : Instant; summary : String }
trait Describe { describe(Self, text : String) -> String }
struct FormFilter { … }                   // mechanical: form only
fn FormFilter::describe(Self, String) -> String   // "4 sentences, 1 link, 1 code block"

enum SessionStatus { Active; Idle; Suspended; Left(resumable~ : Bool); Deleted }   // the recipient's status, as the host reads it from luna/session
enum Reach { StepBoundary; StartTurn; OnResume; OnRenotify; AtScheduledTurn; Hold; Nothing }
fn reach(SessionStatus, muted : Bool) -> Reach

struct Mailbox { … }
fn Mailbox::deliver[D : Describe](Self, D, Message, SessionStatus, muted : Bool) -> MessageNotification?
fn Mailbox::read(Self, MessageId, by : Actor, SessionStatus) -> String raise LagrangeError
fn Mailbox::status(Self, MessageId) -> SenderStatus   // Delivered or Stored, never Read
enum SenderStatus { Delivered; Stored }
```

- `luna/lagrange` does not import `luna/session`; the host maps a session's
  status to lagrange's `SessionStatus`. A suspended recipient's notifications
  go to its suspension log (`OnResume`).
- Every message is stored. A muted counterpart's messages produce no
  notification; `Deleted` receives nothing; a resumable `Left` holds
  notifications for its re-notification conditions (`OnRenotify`); a `Left`
  that is not resumable gets notifications with the format summary only
  (`AtScheduledTurn`), seen if it takes a scheduled turn, and `read` is
  `NotResumable` until it rejoins.
- Content leaves the mailbox only through `read` by the recipient's own tool
  call (invariant 5); `read` by anyone else is `NotAllowed`.
- The filter describes form and, if a describer is supplied, topic; it gives
  no verdict on tone, intent or worth. `FormFilter` uses counts only.
- The sender sees `Delivered` or `Stored`, never whether it was read.

`LagrangeError`: `Unknown`, `NotAllowed(by~, who_can~)`, `NotResumable`. Each implements
`Explain`.

## luna/toolspec

```moonbit
enum Layer { Sessions; Lagrange; Regolith; Task }
struct ToolSpec { name : String; layer : Layer; args : Array[String]; description : String; guaranteed : Bool; control : Bool }
fn catalogue() -> Array[ToolSpec]
enum Lint { MustWord(tool~, word~); MissingWhatNext(tool~); GuaranteedToolMissing(tool~) }
fn lint(Array[ToolSpec]) -> Array[Lint]
```

- The catalogue is the tools table of the architecture page, with
  descriptions written for the session: what happens next and what does not.
- `lint` finds "must", "only if necessary", "as a last resort" in a
  description; a description without a sentence about what happens next; a
  guaranteed tool (`leave`, `log`, `decline`, `rescope`, `read_message`,
  `mute`, `search_memory`) missing from the catalogue or not marked as
  guaranteed. The catalogue lints
  clean; a test checks it.

## Settled while implementing

The first implementation filled gaps in this page. These are now part of the
model; the code is the reference for details.

- **data.** `Schema::declare_` (`declare` is a keyword); `Unsafe` carries
  `variable~` and the rule's index. Two more errors: `ArityMismatch`, and
  `Unsupported` for recursion SQLite's `WITH RECURSIVE` cannot express (mutual
  recursion, a rule using its own head twice). `Timestamp` is the codec for
  `Value::Time`. SQL parameters are numbered. Deprecation is advisory; writes
  to a deprecated attribute still succeed.
- **longtext.** `Sink::write` raises `LongTextError` (`SinkFailed`). A
  message notification announces one message.
- **session.** A session leaves only from `Active`: leaving is a tool call.
  `Resumed` and `Rejoined` land in `Idle`. `resume_notice` drains the
  suspension log, so each entry is told once, and carries the new step limit
  when resuming from a reached step limit. The person behind a subagent does
  not resume its step-limit suspension directly; the starter asks and the
  person approves.
- **resource.** `decide` takes the endpoint; statuses other than 429, 5xx and
  402 are `NotRetryable`, never an environment failure. A parallel job that
  does not fit holds back the jobs behind it, so a wide job does not starve.
  Pausing frees cores only, since paused jobs keep their memory. A writing
  command with a `..` segment is asked. An exclusive command in the
  vocabulary is always asked: the approval is the person's answer.
- **task.** `Proposed` carries the proposer's `counterpart`, and the graph
  computes the decider with `decider()`; a counterpart equal to the proposer's
  own session is refused. `Leased` is accepted only for an open task whose
  dependencies are resolved (one in `ready()`); taking a task from its holder
  goes through `Moved`. Stored and returned arrays are copies. Adopting a proposal applies its changes, and a split makes the task depend
  on its parts. `ready()` lists work only; requests wait for a person. A
  person or the lease holder may withdraw a task; `Moved` raises the lease
  generation.
- **regolith.** `disabled` is `is_disabled`. Disabling, enabling,
  confirming and marking injected add a version with its time. A disabled
  entry is kept unchanged: `confirm` and `supersede` are refused (`Disabled`),
  only `enable` and `mark_injected` stay allowed. `supersede` takes `by~` (the owner's own tool call or the harness).
  Outside content must name its source (`SourceUnnamed`). The store copies
  keyword arrays on the way in and out. `consolidate(store, owner)` reads
  current versions only, skips memories whose source is the counterpart, drops
  `Counterpart` and `Word` keywords and replaces counterpart names in the core
  with "someone". A memory records its attribution when
  the harness knows it at encoding, and consolidation carries it over; it is
  never inferred later, and unknown stays `None`.

Decided by the maintainer after the implementation:

- **A task left waiting on a withdrawn task** neither goes ahead nor is
  withdrawn by the framework. `TaskGraph::orphaned()` lists it, and the
  scheduler raises an `ask` to whoever decides for it (a subagent's parent,
  otherwise the person): go ahead without it, wait on something else, or
  withdraw it too. `Undepends` releases it; the scheduler cannot. A request
  a person declined or cancelled orphans its dependents the same way; only an
  accepted request releases them.
- **A session's self-assessment alone touches a need.** It is its most
  direct account, and it owes nobody a translation into needs. A
  self-assessment with no other signal counts as the kind `Assessed`, which
  need is unknown and not guessed, starts at `Elevated` and is counted for
  rarity on its own.

## What is not modelled here

- Wiring to OpenSeek's loop (`agent/turn_loop.mbt`), the desktop backend, the
  native process-group stub and SQLite at run time. Each pure core has the
  interface the wiring needs.
- Semantic similarity and embeddings.
- Shared state (S11) and the world toolkit (S12), which are not designed.
- The interface flows.
