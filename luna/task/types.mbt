///|
/// The id of a proposal of changes to the task graph.
#derive(Eq, Compare, Hash, Debug, ToJson, FromJson)
pub(all) struct ProposalId {
  value : String
}

///|
/// What was agreed about when a task is done. The scheduler records the
/// agreement and shows it back; it does not decide whether a task is done.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct StopRule {
  /// What counts as done.
  done_when : String
  /// When the session may stop before that, if anything was agreed.
  may_stop_early : String?
  /// The agreed number of steps.
  step_limit : Int32
}

///|
/// The agreement between a session and whoever asked for the task, made
/// before the work starts.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct Contract {
  task : @vocab.TaskId
  asked_by : @vocab.Counterpart
  rule : StopRule
  agreed : @vocab.Instant
}

///|
/// How a task ended, as the session reports it. A reached step limit and an
/// environment failure suspend a session; they are not outcomes, so there
/// is no constructor for them.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum Outcome {
  /// The agreed work is done.
  Completed
  /// Some of it is done and the rest is listed as unfinished.
  Partial
  /// The task would fit better reshaped; `proposal` says how.
  NeedsRescope(proposal~ : String)
  /// The session declines, naming the constraint and what else could work.
  Declined(constraint~ : String, alternatives~ : Array[String])
}

///|
/// A value that was estimated rather than measured, with its basis.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct Estimate {
  what : String
  value : String
  basis : String
}

///|
/// What a session returns for a task. Exact and estimated values are kept
/// apart, and so are done and unfinished items.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct Report {
  outcome : Outcome
  summary : String
  /// A path written through `luna/longtext`, when the text is long.
  body : String?
  exact : Array[String]
  estimated : Array[Estimate]
  done : Array[String]
  unfinished : Array[String]
  /// The steps the work used.
  steps : Int32
}

///|
/// Why a report was not accepted as written.
#derive(Eq, Debug)
pub(all) enum ReportProblem {
  /// The summary has no text.
  EmptySummary
  /// A partial outcome lists nothing as unfinished.
  PartialWithoutUnfinished
  /// A completed outcome lists `count` unfinished items.
  CompletedWithUnfinished(count~ : Int32)
  /// A declined outcome names no constraint.
  DeclinedWithoutConstraint
  /// The estimate of `what` has no basis.
  EstimateWithoutBasis(what~ : String)
}

///|
/// What a task is: work for a session, or a question for a person.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum Node {
  Work(title~ : String)
  Request(question~ : String, options~ : Array[String])
}

///|
/// A person's answer to a request.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum Answer {
  Accept(String)
  Decline
  Cancel
}

///|
/// Where a task stands.
#derive(Eq, Debug)
pub(all) enum Status {
  Open
  Leased(by~ : @vocab.SessionId, gen~ : Int32)
  Closed(Outcome)
  Answered(Answer)
  Withdrawn
}

///|
/// A piece of evidence a session recorded while working.
#derive(Eq, Debug)
pub(all) struct Evidence {
  gen : Int32
  text : String
  at : @vocab.Instant
}

///|
/// One change a session proposes to the graph.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum Change {
  NewTask(id~ : @vocab.TaskId, title~ : String)
  Split(task~ : @vocab.TaskId, into~ : Array[@vocab.TaskId])
  Depend(task~ : @vocab.TaskId, on~ : @vocab.TaskId)
}

///|
/// Who decides a proposal.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum Decider {
  Parent(@vocab.SessionId)
  Person(@vocab.PersonId)
}

///|
/// What was decided about a proposal, and by whom.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum Decision {
  Adopted(by~ : Decider)
  /// An answer to the proposal, not a judgment of the proposer.
  NotAdopted(by~ : Decider, reason~ : String?)
  /// The parent hands the proposal to a person, with its own view beside it.
  Forwarded(by~ : @vocab.SessionId, to~ : @vocab.PersonId, view~ : String?)
}

///|
/// An event in the append-only log the task graph is folded from.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum TaskEvent {
  Created(
    id~ : @vocab.TaskId,
    node~ : Node,
    contract~ : Contract?,
    at~ : @vocab.Instant,
  )
  Depends(task~ : @vocab.TaskId, on~ : @vocab.TaskId)
  /// Removes a dependency: how a person or a deciding session releases a task
  /// left waiting on a withdrawn one, or changes what it waits on.
  Undepends(task~ : @vocab.TaskId, on~ : @vocab.TaskId, by~ : @vocab.Actor)
  Leased(task~ : @vocab.TaskId, session~ : @vocab.SessionId, gen~ : Int32)
  Recorded(
    task~ : @vocab.TaskId,
    gen~ : Int32,
    evidence~ : String,
    at~ : @vocab.Instant,
  )
  Reported(task~ : @vocab.TaskId, gen~ : Int32, report~ : Report)
  Moved(
    task~ : @vocab.TaskId,
    to~ : @vocab.SessionId,
    by~ : @vocab.Actor,
    reason~ : String?,
  )
  Answered(task~ : @vocab.TaskId, answer~ : Answer, by~ : @vocab.PersonId)
  Withdrawn(task~ : @vocab.TaskId, by~ : @vocab.Actor)
  /// `counterpart` is the proposer's counterpart as its session record holds
  /// it; the graph computes the decider from it with `decider()`.
  Proposed(
    id~ : ProposalId,
    by~ : @vocab.SessionId,
    counterpart~ : @vocab.Counterpart,
    changes~ : Array[Change],
  )
  Decided(id~ : ProposalId, decision~ : Decision)
  /// The session `session` was deleted or left: the pending proposals it was to
  /// decide go to `person`, the person behind it. The session layer appends
  /// this; the graph knows no sessions' people.
  DeciderGone(session~ : @vocab.SessionId, person~ : @vocab.PersonId)
}

///|
/// The count of tasks by where they ended up. See `account`.
#derive(Eq, Debug)
pub(all) struct Accounting {
  completed : Int32
  partial : Int32
  rescoped : Int32
  declined : Int32
  open_running : Int32
  open_suspended : Int32
  withdrawn : Int32
}

///|
/// The sum of every place a started task can be.
pub fn Accounting::total(self : Accounting) -> Int32 {
  self.completed +
  self.partial +
  self.rescoped +
  self.declined +
  self.open_running +
  self.open_suspended +
  self.withdrawn
}

///|
/// Whether every one of `started` tasks is in exactly one place.
pub fn Accounting::balances(self : Accounting, started : Int32) -> Bool {
  self.total() == started
}

///|
/// Who decides a proposal from `proposer`'s counterpart: the parent session for
/// a subagent, the person otherwise. A subagent whose starter is gone has a
/// person as counterpart already, so it routes to that person.
/// `person_behind` is the person the proposer's line of sessions answers to.
pub fn decider(
  proposer : @vocab.Counterpart,
  person_behind : @vocab.PersonId,
) -> Decider {
  ignore(person_behind)
  match proposer {
    Session(parent) => Parent(parent)
    Person(person) => Person(person)
  }
}

///|
/// An open task left waiting on dependencies that were withdrawn. It is never
/// released or withdrawn by the framework: whoever decides for it is asked.
#derive(Eq, Debug)
pub(all) struct Orphaned {
  task : @vocab.TaskId
  waits_on : Array[@vocab.TaskId]
}

///|
/// The question put to whoever decides for the orphaned task, and its options.
pub fn Orphaned::question(self : Orphaned) -> (String, Array[String]) {
  let on = self.waits_on.map(t => t.value).join(", ")
  (
    "Task \{self.task.value} is waiting on \{on}, which did not go ahead (withdrawn, declined or sent back for a rescope). Should it go ahead without it, wait on something else, or be withdrawn too?",
    ["go ahead without it", "wait on something else", "withdraw it too"],
  )
}
