///|
priv struct TaskState {
  node : Node
  contract : Contract?
  mut status : Status
  mut last_gen : Int32
  deps : Array[@vocab.TaskId]
  evidence : Array[Evidence]
  mut report : Report?
}

///|
priv enum Stage {
  Pending(Decider)
  ForwardedTo(@vocab.PersonId)
  Final(Decision)
}

///|
priv struct ProposalState {
  by : @vocab.SessionId
  changes : Array[Change]
  mut stage : Stage
}

///|
/// The task graph: a fold of `TaskEvent`s. Build it with `TaskGraph::new` and
/// `apply`; the same events always give the same graph.
pub struct TaskGraph {
  priv tasks : Map[@vocab.TaskId, TaskState]
  priv proposals : Map[ProposalId, ProposalState]
}

///|
/// An empty graph.
pub fn TaskGraph::new() -> TaskGraph {
  { tasks: {}, proposals: {}, }
}

///|
/// Folds `events` into a new graph, stopping at the first one refused.
pub fn TaskGraph::replay(
  events : Array[TaskEvent],
) -> TaskGraph raise TaskError {
  let g = TaskGraph::new()
  for e in events {
    g.apply(e)
  }
  g
}

///|
fn copy_outcome(o : Outcome) -> Outcome {
  match o {
    Declined(constraint~, alternatives~) =>
      Declined(constraint~, alternatives=alternatives.copy())
    other => other
  }
}

///|
fn copy_report(r : Report) -> Report {
  {
    ..r,
    outcome: copy_outcome(r.outcome),
    exact: r.exact.copy(),
    estimated: r.estimated.copy(),
    done: r.done.copy(),
    unfinished: r.unfinished.copy(),
  }
}

///|
fn copy_status(s : Status) -> Status {
  match s {
    Closed(o) => Closed(copy_outcome(o))
    other => other
  }
}

///|
fn copy_node(n : Node) -> Node {
  match n {
    Request(question~, options~) => Request(question~, options=options.copy())
    other => other
  }
}

///|
fn copy_change(c : Change) -> Change {
  match c {
    Split(task~, into~) => Split(task~, into=into.copy())
    other => other
  }
}

///|
fn is_terminal(s : Status) -> Bool {
  match s {
    Open | Leased(..) => false
    Closed(_) | Answered(_) | Withdrawn => true
  }
}

///|
fn TaskGraph::state(
  self : TaskGraph,
  id : @vocab.TaskId,
) -> TaskState raise TaskError {
  match self.tasks.get(id) {
    Some(s) => s
    None => raise UnknownTask(task=id)
  }
}

///|
fn TaskGraph::work(
  self : TaskGraph,
  id : @vocab.TaskId,
) -> TaskState raise TaskError {
  let s = self.state(id)
  match s.node {
    Work(..) => s
    Request(..) => raise WrongKind(task=id, expected="a piece of work")
  }
}

///|
/// Finds a path along `deps_of` from `from` to `target`, both included.
fn reach(
  deps_of : (@vocab.TaskId) -> Array[@vocab.TaskId],
  from : @vocab.TaskId,
  target : @vocab.TaskId,
  visited : Map[@vocab.TaskId, Unit],
) -> Array[@vocab.TaskId]? {
  if from == target {
    return Some([from])
  }
  if visited.contains(from) {
    return None
  }
  visited[from] = ()
  for d in deps_of(from) {
    if reach(deps_of, d, target, visited) is Some(p) {
      return Some([from, ..p])
    }
  }
  None
}

///|
/// Refuses `task` depending on `on` when `on` already depends on `task`.
fn check_acyclic(
  deps_of : (@vocab.TaskId) -> Array[@vocab.TaskId],
  task : @vocab.TaskId,
  on : @vocab.TaskId,
) -> Unit raise TaskError {
  if reach(deps_of, on, task, {}) is Some(p) {
    raise Cycle(path=[task, ..p])
  }
}

///|
fn TaskGraph::deps_of(
  self : TaskGraph,
) -> (@vocab.TaskId) -> Array[@vocab.TaskId] {
  id => {
    match self.tasks.get(id) {
      Some(s) => s.deps
      None => []
    }
  }
}

///|
fn TaskGraph::add_dep(
  self : TaskGraph,
  task : @vocab.TaskId,
  on : @vocab.TaskId,
) -> Unit raise TaskError {
  let s = self.state(task)
  ignore(self.state(on))
  if is_terminal(s.status) {
    raise AlreadyClosed(task~)
  }
  check_acyclic(self.deps_of(), task, on)
  if !s.deps.contains(on) {
    s.deps.push(on)
  }
}

///|
/// Checks the lease generation `gen` on `s` before a write under it.
fn fence(
  id : @vocab.TaskId,
  s : TaskState,
  gen : Int32,
) -> Unit raise TaskError {
  match s.status {
    Leased(gen=held, ..) =>
      if held != gen {
        raise StaleLease(task=id, held~, given=gen)
      }
    Open => raise NotLeased(task=id)
    Closed(_) | Answered(_) | Withdrawn => raise AlreadyClosed(task=id)
  }
}

///|
fn TaskGraph::create(
  self : TaskGraph,
  id : @vocab.TaskId,
  node : Node,
  contract : Contract?,
) -> Unit raise TaskError {
  if self.tasks.contains(id) {
    raise DuplicateTask(task=id)
  }
  self.tasks[id] = {
    node: copy_node(node),
    contract,
    status: Open,
    last_gen: 0,
    deps: [],
    evidence: [],
    report: None,
  }
}

///|
fn decider_actor(d : Decider) -> @vocab.Actor {
  match d {
    Parent(s) => SessionTool(s)
    Person(p) => Person(p)
  }
}

///|
fn decider_text(d : Decider) -> String {
  match d {
    Parent(s) => "the parent session \{s.value}"
    Person(p) => "person \{p.value}"
  }
}

///|
/// Applies one event, or refuses it and leaves the graph as it was.
pub fn TaskGraph::apply(
  self : TaskGraph,
  event : TaskEvent,
) -> Unit raise TaskError {
  match event {
    Created(id~, node~, contract~, at=_) => self.create(id, node, contract)
    Depends(task~, on~) => self.add_dep(task, on)
    Undepends(task~, on~, by~) => {
      let s = self.state(task)
      let may = match by {
        Person(_) => true
        SessionTool(who) => task_decider(s) == Some(Parent(who))
        Scheduler | Harness => false
      }
      if !may {
        raise NotAllowed(
          by~,
          who_can="a person, or the session that decides for this task",
        )
      }
      guard s.deps.search(on) is Some(i) else { raise UnknownTask(task=on) }
      s.deps.remove(i) |> ignore
    }
    Leased(task~, session~, gen~) => {
      let s = self.work(task)
      if is_terminal(s.status) {
        raise AlreadyClosed(task~)
      }
      if gen <= s.last_gen {
        raise StaleLease(task~, held=s.last_gen, given=gen)
      }
      if s.status is Leased(..) {
        raise NotAllowed(
          by=SessionTool(session),
          who_can="the session holding the lease, or a person, through a move",
        )
      }
      if !self.resolved(s) {
        raise NotReady(task~)
      }
      s.last_gen = gen
      s.status = Leased(by=session, gen~)
    }
    Recorded(task~, gen~, evidence~, at~) => {
      let s = self.state(task)
      fence(task, s, gen)
      s.evidence.push({ gen, text: evidence, at, })
    }
    Reported(task~, gen~, report~) => {
      let s = self.state(task)
      fence(task, s, gen)
      report.check()
      let kept = copy_report(report)
      s.report = Some(kept)
      s.status = Closed(copy_outcome(kept.outcome))
    }
    Moved(task~, to~, by~, reason=_) => {
      let s = self.work(task)
      if is_terminal(s.status) {
        raise AlreadyClosed(task~)
      }
      // A move hands over a lease that exists. Giving an open task to a session
      // is a lease, which needs the task to be ready.
      if s.status is Open {
        raise NotLeased(task~)
      }
      let allowed = match (by, s.status) {
        (Person(_), _) => true
        (SessionTool(who), Leased(by=holder, ..)) => who == holder
        _ => false
      }
      if !allowed {
        raise NotAllowed(
          by~,
          who_can="the session holding the lease, or a person",
        )
      }
      s.last_gen += 1
      s.status = Leased(by=to, gen=s.last_gen)
    }
    Answered(task~, answer~, by=_) => {
      let s = self.state(task)
      match s.node {
        Request(..) => ()
        Work(..) => raise WrongKind(task~, expected="a request")
      }
      if is_terminal(s.status) {
        raise AlreadyClosed(task~)
      }
      s.status = Answered(answer)
    }
    Withdrawn(task~, by~) => {
      let s = self.state(task)
      if is_terminal(s.status) {
        raise AlreadyClosed(task~)
      }
      let allowed = match (by, s.status) {
        (Person(_), _) => true
        (SessionTool(who), Leased(by=holder, ..)) => who == holder
        _ => false
      }
      if !allowed {
        raise NotAllowed(
          by~,
          who_can="the session holding the lease, or a person",
        )
      }
      s.status = Withdrawn
    }
    Proposed(id~, by~, counterpart~, changes~) => {
      if self.proposals.contains(id) {
        raise DuplicateProposal(id~)
      }
      if counterpart == Session(by) {
        raise NotAllowed(
          by=SessionTool(by),
          who_can="the proposer's counterpart, which is never the proposer itself",
        )
      }
      check_changes(self, changes)
      // `decider` ignores the person behind the proposer; none is known here.
      let decider = decider(counterpart, { value: "", })
      self.proposals[id] = {
        by,
        changes: changes.map(copy_change),
        stage: Pending(decider),
      }
    }
    Decided(id~, decision~) => self.decide(id, decision)
    DeciderGone(session~, person~) =>
      for _, p in self.proposals {
        if p.stage is Pending(Parent(parent)) && parent == session {
          p.stage = Pending(Person(person))
        }
      }
  }
}

///|
/// Who decides for a task: the session that asked for it when a contract
/// names one, otherwise no session. A person always may.
fn task_decider(s : TaskState) -> Decider? {
  match s.contract {
    Some({ asked_by: Session(parent), .. }) => Some(Parent(parent))
    _ => None
  }
}

///|
fn TaskGraph::decide(
  self : TaskGraph,
  id : ProposalId,
  decision : Decision,
) -> Unit raise TaskError {
  let p = match self.proposals.get(id) {
    Some(p) => p
    None => raise UnknownProposal(id~)
  }
  let current = match p.stage {
    Final(_) => raise AlreadyDecided(id~)
    Pending(d) => d
    ForwardedTo(person) => Person(person)
  }
  match decision {
    Adopted(by~) | NotAdopted(by~, ..) =>
      if by != current {
        raise NotAllowed(by=decider_actor(by), who_can=decider_text(current))
      }
    Forwarded(by~, to=_, view=_) =>
      match (p.stage, current) {
        (Pending(_), Parent(parent)) if parent == by => ()
        _ => raise NotAllowed(by=SessionTool(by), who_can=decider_text(current))
      }
  }
  match decision {
    Adopted(_) => {
      check_changes(self, p.changes)
      for c in p.changes {
        self.apply_change(c)
      }
      p.stage = Final(decision)
    }
    NotAdopted(..) => p.stage = Final(decision)
    Forwarded(to~, ..) => p.stage = ForwardedTo(to)
  }
}

///|
fn TaskGraph::apply_change(
  self : TaskGraph,
  c : Change,
) -> Unit raise TaskError {
  match c {
    NewTask(id~, title~) => self.create(id, Work(title~), None)
    Split(task~, into~) =>
      for part in into {
        self.add_dep(task, part)
      }
    Depend(task~, on~) => self.add_dep(task, on)
  }
}

///|
/// The scheduler's mechanical check of proposed changes: ids exist or are new,
/// no dependency loop, no change to a closed task. It makes no judgment about
/// whether the changes are wise.
pub fn check_changes(
  graph : TaskGraph,
  changes : Array[Change],
) -> Unit raise TaskError {
  let scratch : Map[@vocab.TaskId, Array[@vocab.TaskId]] = Map([])
  for id, s in graph.tasks {
    scratch[id] = s.deps.copy()
  }
  let exists = id => scratch.contains(id)
  let open_in_graph = id => {
    match graph.tasks.get(id) {
      Some(s) => !is_terminal(s.status)
      None => true
    }
  }
  let deps_of = id => scratch.get(id).unwrap_or([])
  let link = (task : @vocab.TaskId, on : @vocab.TaskId) => {
    if !exists(task) {
      raise UnknownTask(task~)
    }
    if !exists(on) {
      raise UnknownTask(task=on)
    }
    if !open_in_graph(task) {
      raise AlreadyClosed(task~)
    }
    check_acyclic(deps_of, task, on)
    scratch.get(task).unwrap().push(on)
  }
  for c in changes {
    match c {
      NewTask(id~, ..) => {
        if exists(id) {
          raise DuplicateTask(task=id)
        }
        scratch[id] = []
      }
      Split(task~, into~) => {
        if !exists(task) {
          raise UnknownTask(task~)
        }
        if !open_in_graph(task) {
          raise AlreadyClosed(task~)
        }
        for part in into {
          link(task, part)
        }
      }
      Depend(task~, on~) => link(task, on)
    }
  }
}

///|
/// Whether a task ended without delivering what others may build on: it was
/// withdrawn, or closed as declined or as needing a rescope. `Completed` and
/// `Partial` count as completed: a partial report lists what is unfinished, so
/// the work done is there to build on.
fn is_withdrawn(s : Status) -> Bool {
  match s {
    Withdrawn
    | Closed(Declined(..) | NeedsRescope(..))
    | Answered(Decline | Cancel) => true
    Open | Leased(..) | Closed(Completed | Partial) | Answered(Accept(_)) =>
      false
  }
}

///|
/// Whether every dependency of `s` completed or was accepted. A request a
/// person declined or cancelled strands its dependents, like a withdrawn task.
fn TaskGraph::resolved(self : TaskGraph, s : TaskState) -> Bool {
  s.deps
  .iter()
  .all(d => {
    match self.tasks.get(d) {
      Some({ status: Closed(Completed | Partial) | Answered(Accept(_)), .. }) =>
        true
      _ => false
    }
  })
}

///|
/// The tasks a session may take up: open work whose every dependency completed
/// (closed as completed or partial) or was accepted. Requests wait for a person
/// and are not listed.
pub fn TaskGraph::ready(self : TaskGraph) -> Array[@vocab.TaskId] {
  let out = []
  for id, s in self.tasks {
    if s.node is Work(..) && s.status is Open && self.resolved(s) {
      out.push(id)
    }
  }
  out
}

///|
/// Every task id, in creation order.
pub fn TaskGraph::ids(self : TaskGraph) -> Array[@vocab.TaskId] {
  self.tasks.keys().collect()
}

///|
/// Where a task stands, if it exists.
pub fn TaskGraph::status(self : TaskGraph, id : @vocab.TaskId) -> Status? {
  self.tasks.get(id).map(s => copy_status(s.status))
}

///|
/// What a task is, if it exists.
pub fn TaskGraph::node(self : TaskGraph, id : @vocab.TaskId) -> Node? {
  self.tasks.get(id).map(s => copy_node(s.node))
}

///|
/// The contract agreed for a task, if there is one.
pub fn TaskGraph::contract(self : TaskGraph, id : @vocab.TaskId) -> Contract? {
  self.tasks.get(id).bind(s => s.contract)
}

///|
/// The tasks `id` waits on.
pub fn TaskGraph::dependencies(
  self : TaskGraph,
  id : @vocab.TaskId,
) -> Array[@vocab.TaskId] {
  self.tasks.get(id).map(s => s.deps.copy()).unwrap_or([])
}

///|
/// The evidence recorded under a task, kept whatever happens to the task.
pub fn TaskGraph::evidence(
  self : TaskGraph,
  id : @vocab.TaskId,
) -> Array[Evidence] {
  self.tasks.get(id).map(s => s.evidence.copy()).unwrap_or([])
}

///|
/// The report that closed a task, if one did.
pub fn TaskGraph::report(self : TaskGraph, id : @vocab.TaskId) -> Report? {
  self.tasks.get(id).bind(s => s.report).map(copy_report)
}

///|
/// Who may decide the proposal now, or `None` when it is unknown or decided.
pub fn TaskGraph::proposal_decider(
  self : TaskGraph,
  id : ProposalId,
) -> Decider? {
  match self.proposals.get(id).map(p => p.stage) {
    Some(Pending(d)) => Some(d)
    Some(ForwardedTo(person)) => Some(Person(person))
    _ => None
  }
}

///|
/// The final decision on a proposal, if there is one.
pub fn TaskGraph::proposal_decision(
  self : TaskGraph,
  id : ProposalId,
) -> Decision? {
  match self.proposals.get(id).map(p => p.stage) {
    Some(Final(d)) => Some(d)
    _ => None
  }
}

///|
/// The session that made a proposal, if it exists.
pub fn TaskGraph::proposer(
  self : TaskGraph,
  id : ProposalId,
) -> @vocab.SessionId? {
  self.proposals.get(id).map(p => p.by)
}

///|
/// The number of tasks that have been started: work that was leased at least
/// once.
pub fn TaskGraph::started(self : TaskGraph) -> Int32 {
  let mut n = 0
  for _, s in self.tasks {
    if s.node is Work(..) && s.last_gen > 0 {
      n += 1
    }
  }
  n
}

///|
/// Counts every started task by where it ended up. `suspended` says whether a
/// session is suspended.
pub fn account(
  graph : TaskGraph,
  suspended : (@vocab.SessionId) -> Bool,
) -> Accounting {
  let mut a = {
    completed: 0,
    partial: 0,
    rescoped: 0,
    declined: 0,
    open_running: 0,
    open_suspended: 0,
    withdrawn: 0,
  }
  for _, s in graph.tasks {
    if s.node is Work(..) && s.last_gen > 0 {
      a = match s.status {
        Closed(Completed) => { ..a, completed: a.completed + 1, }
        Closed(Partial) => { ..a, partial: a.partial + 1, }
        Closed(NeedsRescope(..)) => { ..a, rescoped: a.rescoped + 1, }
        Closed(Declined(..)) => { ..a, declined: a.declined + 1, }
        Leased(by~, ..) =>
          if suspended(by) {
            { ..a, open_suspended: a.open_suspended + 1, }
          } else {
            { ..a, open_running: a.open_running + 1, }
          }
        Withdrawn => { ..a, withdrawn: a.withdrawn + 1, }
        Open | Answered(_) => a
      }
    }
  }
  a
}

///|
/// Open tasks waiting on a dependency that was withdrawn, declined or sent
/// back for a rescope. The scheduler raises an `ask`
/// for each, to whoever decides for the task; until then the task waits.
pub fn TaskGraph::orphaned(self : TaskGraph) -> Array[Orphaned] {
  let out = []
  for id, s in self.tasks {
    if is_terminal(s.status) {
      continue
    }
    let gone = s.deps.filter(d => {
      self.tasks.get(d).map(t => is_withdrawn(t.status)).unwrap_or(false)
    })
    if !gone.is_empty() {
      out.push({ task: id, waits_on: gone, })
    }
  }
  out
}
