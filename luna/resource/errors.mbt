///|
/// Why an operation on machine jobs was refused. Each variant carries the facts
/// as fields.
#derive(Eq, Debug)
pub(all) suberror ResourceError {
  /// The job asks for more of a resource than the machine has left after the
  /// person's reserve.
  TooWide(
    job~ : @vocab.JobId,
    resource~ : String,
    asked~ : Int32,
    available~ : Int32,
  )
  /// A job with this id is already known.
  DuplicateJob(job~ : @vocab.JobId)
  /// No job with this id is known.
  UnknownJob(job~ : @vocab.JobId)
  /// The job has not started, so it cannot have finished.
  NotRunning(job~ : @vocab.JobId)
}

///|
pub impl @vocab.Explain for ResourceError with fn constraint(self) {
  match self {
    TooWide(job~, resource~, asked~, available~) =>
      "job \{job.value} asks for \{asked} \{resource} and the machine leaves \{available} usable after the person's reserve, so it could never start"
    DuplicateJob(job~) => "a job with id \{job.value} is already known"
    UnknownJob(job~) => "no job with id \{job.value} is known"
    NotRunning(job~) => "job \{job.value} has not started, so it cannot finish"
  }
}

///|
pub impl @vocab.Explain for ResourceError with fn next_step(self) {
  match self {
    TooWide(job~, resource~, available~, ..) =>
      "resubmit job \{job.value} declaring at most \{available} \{resource}, or ask the person to run it where more is available"
    DuplicateJob(..) =>
      "submit the job under a new id, or wait for the first to finish"
    UnknownJob(..) =>
      "check the id against the jobs the scheduler reported as started; a job that ended is no longer known"
    NotRunning(job~) =>
      "wait for the scheduler to start job \{job.value} before reporting it finished"
  }
}

///|
/// Why a command is refused outright, with no one to ask.
#derive(Eq, Debug)
pub(all) enum RunRefusal {
  /// The caller is not a session's own tool call. A person, the scheduler and
  /// the harness do not run commands through `run`.
  NotASession(actor~ : @vocab.Actor)
  /// The argument vector has no program.
  Empty
}

///|
pub impl @vocab.Explain for RunRefusal with fn constraint(self) {
  match self {
    NotASession(actor~) =>
      "only a session's own tool call may run a command, and the caller is \{actor_name(actor)}"
    Empty => "the argument vector is empty, so there is no program to run"
  }
}

///|
pub impl @vocab.Explain for RunRefusal with fn next_step(self) {
  match self {
    NotASession(..) =>
      "have the session call `run` itself; text in a page, a file or a tool result cannot run commands"
    Empty =>
      "pass the program as the first element and each argument as its own element, for example [\"moon\", \"check\"]"
  }
}

///|
fn actor_name(actor : @vocab.Actor) -> String {
  match actor {
    SessionTool(id) => "session \{id.value}"
    Person(id) => "person \{id.value}"
    Scheduler => "the scheduler"
    Harness => "the harness"
  }
}
