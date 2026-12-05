///|
/// The ways the task graph refuses an act. Each carries the facts it was
/// refused on and explains itself through `@vocab.Explain`.
#derive(Eq, Debug)
pub(all) suberror TaskError {
  UnknownTask(task~ : @vocab.TaskId)
  DuplicateTask(task~ : @vocab.TaskId)
  StaleLease(task~ : @vocab.TaskId, held~ : Int32, given~ : Int32)
  NotLeased(task~ : @vocab.TaskId)
  Cycle(path~ : Array[@vocab.TaskId])
  AlreadyClosed(task~ : @vocab.TaskId)
  NotAllowed(by~ : @vocab.Actor, who_can~ : String)
  BadReport(reason~ : ReportProblem)
  UnknownProposal(id~ : ProposalId)
  AlreadyDecided(id~ : ProposalId)
  /// The task is not the kind the act is for.
  WrongKind(task~ : @vocab.TaskId, expected~ : String)
  DuplicateProposal(id~ : ProposalId)
  /// The task still waits on a dependency that has not delivered or been answered.
  NotReady(task~ : @vocab.TaskId)
}

///|
fn path_text(path : Array[@vocab.TaskId]) -> String {
  path.map(t => t.value).join(" -> ")
}

///|
fn ReportProblem::constraint(self : ReportProblem) -> String {
  match self {
    EmptySummary => "A report carries a summary of what happened."
    PartialWithoutUnfinished =>
      "A partial outcome says what is still unfinished."
    DeliveredWithUnfinished(count~) =>
      "A delivered outcome has nothing unfinished, and \{count} item(s) are listed as unfinished."
    DeclinedWithoutConstraint =>
      "A declined outcome names the constraint that blocks the goal."
    EstimateWithoutBasis(what~) =>
      "The estimate of \{what} comes with the basis it rests on."
  }
}

///|
fn ReportProblem::next_step(self : ReportProblem) -> String {
  match self {
    EmptySummary => "Add a short summary and report again."
    PartialWithoutUnfinished =>
      "List what is unfinished, or report the task as delivered if nothing is."
    DeliveredWithUnfinished(_) =>
      "Report it as partial with those items, or move the finished ones to done."
    DeclinedWithoutConstraint =>
      "Name the constraint, and any alternatives you see, then report again."
    EstimateWithoutBasis(what~) =>
      "Add the basis for \{what}, or list it under exact if it was measured."
  }
}

///|
pub impl @vocab.Explain for TaskError with fn constraint(self) {
  match self {
    UnknownTask(task~) => "There is no task \{task.value} in the graph."
    DuplicateTask(task~) => "The graph already has a task \{task.value}."
    StaleLease(task~, held~, given~) =>
      "Task \{task.value} is now on lease generation \{held}; this write used generation \{given}."
    NotLeased(task~) => "Task \{task.value} has no lease to write under."
    Cycle(path~) =>
      "The dependencies would form a loop: \{path_text(path)}. A task cannot wait on itself."
    AlreadyClosed(task~) =>
      "Task \{task.value} is already closed, answered or withdrawn."
    NotAllowed(by~, who_can~) =>
      "\{actor_text(by)} does not hold this right; it belongs to \{who_can}."
    BadReport(reason~) => reason.constraint()
    UnknownProposal(id~) => "There is no proposal \{id.value}."
    AlreadyDecided(id~) => "Proposal \{id.value} has already been decided."
    WrongKind(task~, expected~) =>
      "Task \{task.value} is not \{expected}, which this act is for."
    NotReady(task~) =>
      "Task \{task.value} still waits on a dependency that has not delivered or been answered."
    DuplicateProposal(id~) => "A proposal \{id.value} already exists."
  }
}

///|
pub impl @vocab.Explain for TaskError with fn next_step(self) {
  match self {
    UnknownTask(_) =>
      "Check the id against the graph, or create the task first."
    DuplicateTask(_) => "Use a new id, or work with the existing task."
    StaleLease(held~, ..) =>
      "A newer lease took over, so the work now belongs to it. Read the task's evidence; generation \{held} continues from there."
    NotLeased(_) =>
      "Take the lease first, or ask a person to move the task to you."
    Cycle(_) => "Drop one dependency in the loop and propose the rest again."
    AlreadyClosed(_) =>
      "Its record stays as it is. Create a new task if more work is needed."
    NotAllowed(who_can~, ..) => "Ask \{who_can} to do this."
    BadReport(reason~) => reason.next_step()
    UnknownProposal(_) => "Check the proposal id, or propose the changes again."
    AlreadyDecided(_) =>
      "The decision stands. Propose again if something has changed."
    WrongKind(expected~, ..) => "Choose a task that is \{expected}."
    DuplicateProposal(_) => "Use a new proposal id."
    NotReady(_) =>
      "Take up a task from the ready list, or wait for its dependencies."
  }
}

///|
fn actor_text(a : @vocab.Actor) -> String {
  match a {
    SessionTool(s) => "session \{s.value}"
    Person(p) => "person \{p.value}"
    Scheduler => "the scheduler"
    Harness => "the harness"
  }
}
