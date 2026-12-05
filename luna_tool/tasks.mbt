///|
/// Which tool raised a request: a question (`ask`), a refusal (`decline`) or
/// a smaller or different scope (`rescope`).
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum RequestKind {
  Ask
  Decline
  Rescope
}

///|
/// One line of a session's task log, `<session dir>/tasks.jsonl`: an event of
/// the task graph (`luna/task`), with what the graph does not hold. `kind`
/// marks the `Created` of a request with the tool that raised it; `words` are
/// the person's words with an `Answered`, if they gave any.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct TaskLine {
  event : @task.TaskEvent
  kind : RequestKind?
  words : String?
}

///|
/// The session's task graph, folded from its task log. Only this engine
/// writes the log: the session through its task tools, and the person's
/// answers to its requests through `answer`.
pub struct Tasks {
  path : String
  session : @vocab.SessionId
  person : @vocab.PersonId
  clock : () -> Int64
  lines : Array[TaskLine]
  mut graph : @task.TaskGraph
}

///|
/// The person a top-level session answers to. There is one per engine, so
/// the id names the role, not anyone in particular.
let the_person : @vocab.PersonId = { value: "person", }

///|
/// Load the task log at `path` for session `session`. A missing log is an
/// empty graph; see `read_task_log` for what else is tolerated.
pub async fn Tasks::load(
  path : String,
  session~ : String,
  clock~ : () -> Int64,
) -> Tasks {
  let (lines, torn) = read_task_lines(path)
  // A cut-off last line would otherwise run into the next append and spoil
  // the log: write back what was read whole.
  if torn {
    let text = StringBuilder()
    for line in lines {
      text.write_string(ToJson::to_json(line).stringify())
      text.write_char('\n')
    }
    @fs.write_text(path, text.to_string())
  }
  let graph = @task.TaskGraph::replay(lines.map(line => line.event)) catch {
    _ => raise TaskLogUnreadable(path~)
  }
  {
    path,
    session: { value: session, },
    person: the_person,
    clock,
    lines,
    graph,
  }
}

///|
/// The graph as folded so far.
pub fn Tasks::graph(self : Tasks) -> @task.TaskGraph {
  self.graph
}

///|
/// The tool that raised request `id`, if `id` is a request.
pub fn Tasks::request_kind(self : Tasks, id : String) -> RequestKind? {
  for line in self.lines {
    if line.event is Created(id=created, ..) && created.value == id {
      return line.kind
    }
  }
  None
}

///|
/// Check `lines` against the graph and append them to the log in one write.
/// Nothing is written when the graph refuses any of them.
async fn Tasks::commit(self : Tasks, lines : Array[TaskLine]) -> Unit {
  let graph = @task.TaskGraph::replay(
    [..self.lines.map(line => line.event), ..lines.map(line => line.event)],
  ) catch {
    error => raise TaskRefused(error)
  }
  let text = StringBuilder()
  for line in lines {
    text.write_string(ToJson::to_json(line).stringify())
    text.write_char('\n')
  }
  append_lines(self.path, text.to_string())
  self.lines.append(lines)
  self.graph = graph
}

///|
fn event(e : @task.TaskEvent) -> TaskLine {
  { event: e, kind: None, words: None, }
}

///|
fn Tasks::now(self : Tasks) -> @vocab.Instant {
  { ms: (self.clock)(), }
}

///|
/// A fresh id with `prefix`: `t` for work, `r` for a request. Numbers count
/// every node, so no two ids share a number.
fn Tasks::fresh_id(
  self : Tasks,
  prefix : String,
  offset~ : Int32 = 0,
) -> @vocab.TaskId {
  { value: "\{prefix}\{self.graph.ids().length() + 1 + offset}", }
}

///|
/// The highest lease generation task `id` has had.
fn Tasks::last_gen(self : Tasks, id : @vocab.TaskId) -> Int32 {
  let mut gen = 0
  for line in self.lines {
    match line.event {
      Leased(task~, gen=g, ..) if task == id && g > gen => gen = g
      Moved(task~, ..) if task == id => gen += 1
      _ => ()
    }
  }
  gen
}

///|
/// The generation of this session's lease on `id`, if it holds one.
fn Tasks::held_gen(self : Tasks, id : @vocab.TaskId) -> Int32? {
  match self.graph.status(id) {
    Some(Leased(by~, gen~)) if by == self.session => Some(gen)
    _ => None
  }
}

///|
/// The tasks this session holds a lease on.
fn Tasks::held(self : Tasks) -> Array[@vocab.TaskId] {
  self.graph.ids().filter(id => self.held_gen(id) is Some(_))
}

///|
/// Add a piece of work, waiting on `after`.
async fn Tasks::add(
  self : Tasks,
  title : String,
  after : Array[@vocab.TaskId],
) -> @vocab.TaskId {
  let id = self.fresh_id("t")
  self.commit(
    [
      event(Created(id~, node=Work(title~), contract=None, at=self.now())),
      ..after.map(on => event(Depends(task=id, on~))),
    ],
  )
  id
}

///|
/// Split `task` into parts with `titles`; the task waits on every part.
async fn Tasks::split(
  self : Tasks,
  task : @vocab.TaskId,
  titles : Array[String],
) -> Array[@vocab.TaskId] {
  let ids = titles.mapi((i, _) => self.fresh_id("t", offset=i))
  let lines = []
  for i, title in titles {
    lines.push(
      event(Created(id=ids[i], node=Work(title~), contract=None, at=self.now())),
    )
  }
  for id in ids {
    lines.push(event(Depends(task~, on=id)))
  }
  self.commit(lines)
  ids
}

///|
/// Make `task` wait on `on`.
async fn Tasks::depend(
  self : Tasks,
  task : @vocab.TaskId,
  on : @vocab.TaskId,
) -> Unit {
  self.commit([event(Depends(task~, on~))])
}

///|
/// Take a lease on `task` for this session.
async fn Tasks::claim(self : Tasks, task : @vocab.TaskId) -> Unit {
  let gen = self.last_gen(task) + 1
  self.commit([event(Leased(task~, session=self.session, gen~))])
}

///|
/// Record `evidence` under `task`, which this session holds.
async fn Tasks::save_evidence(
  self : Tasks,
  task : @vocab.TaskId,
  evidence : String,
) -> Unit {
  let gen = self.held_gen(task).unwrap_or(0)
  self.commit([event(Recorded(task~, gen~, evidence~, at=self.now()))])
}

///|
/// Close `task`, which this session holds, with `report`.
async fn Tasks::report(
  self : Tasks,
  task : @vocab.TaskId,
  report : @task.Report,
) -> Unit {
  let gen = self.held_gen(task).unwrap_or(0)
  self.commit([event(Reported(task~, gen~, report~))])
}

///|
/// Raise a request of `kind` to the person, closing `task` with `report`
/// first when the request ends a task this session holds.
async fn Tasks::request(
  self : Tasks,
  kind : RequestKind,
  question : String,
  options : Array[String],
  closing? : (@vocab.TaskId, @task.Report),
) -> @vocab.TaskId {
  let id = self.fresh_id("r")
  let lines = []
  if closing is Some((task, report)) {
    let gen = self.held_gen(task).unwrap_or(0)
    lines.push(event(Reported(task~, gen~, report~)))
  }
  lines.push({
    event: Created(
      id~,
      node=Request(question~, options~),
      contract=None,
      at=self.now(),
    ),
    kind: Some(kind),
    words: None,
  })
  self.commit(lines)
  id
}

///|
/// Record the person's answer to request `id`, with their words if they gave
/// any, and return the notice that tells the session.
pub async fn Tasks::answer(
  self : Tasks,
  id : String,
  answer : @openseek_protocol.RequestAnswer,
  text~ : String?,
) -> String {
  let task : @vocab.TaskId = { value: id, }
  let words = text.filter(text => !text.is_blank())
  let graph_answer : @task.Answer = match answer {
    Accept => Accept(words.unwrap_or(""))
    Decline => Decline
    Cancel => Cancel
  }
  let before = self.graph.ready()
  self.commit([
    {
      event: Answered(task~, answer=graph_answer, by=self.person),
      kind: None,
      words,
    },
  ])
  self.answer_notice(task, answer, words, before)
}

///|
fn Tasks::answer_notice(
  self : Tasks,
  id : @vocab.TaskId,
  answer : @openseek_protocol.RequestAnswer,
  words : String?,
  ready_before : Array[@vocab.TaskId],
) -> String {
  let lines = [@openseek_protocol.request_answer_line(id.value, answer)]
  let what = match self.graph.node(id) {
    Some(Request(question~, ..)) =>
      match self.request_kind(id.value) {
        Some(Decline) => "your refusal (\"\{question}\")"
        Some(Rescope) => "your proposed scope (\"\{question}\")"
        Some(Ask) | None => "your question (\"\{question}\")"
      }
    _ => "your request"
  }
  let verb = match answer {
    Accept => "accepted"
    Decline => "declined"
    Cancel => "cancelled"
  }
  lines.push("Your counterpart \{verb} \{what}.")
  if words is Some(words) {
    lines.push("Their words: \{words}")
  }
  let released = self.graph
    .ready()
    .filter(task => {
      !ready_before.contains(task) && self.graph.dependencies(task).contains(id)
    })
  if !released.is_empty() {
    lines.push("Now ready: \{self.names(released)}.")
  }
  let orphaned = self.graph
    .orphaned()
    .filter(s => s.waits_on.contains(id))
    .map(s => s.task)
  if !orphaned.is_empty() {
    lines.push(
      "Waiting on it and now orphaned: \{self.names(orphaned)}. They stay as they are; you can make them wait on something else with depend, or end them with decline or rescope once you hold them.",
    )
  }
  lines.join("\n")
}

///|
fn Tasks::names(self : Tasks, ids : Array[@vocab.TaskId]) -> String {
  ids
  .map(id => {
    match self.graph.node(id) {
      Some(Work(title~)) => "\{id.value} \"\{title}\""
      Some(Request(question~, ..)) => "\{id.value} \"\{question}\""
      None => id.value
    }
  })
  .join(", ")
}

///|
/// Read the task log at `path`. A missing file is an empty log. A torn last
/// line, from a write cut off by a crash, is ignored; any other line that does
/// not decode is an error, so a log is never misread.
pub async fn read_task_log(path : String) -> Array[TaskLine] {
  read_task_lines(path).0
}

///|
/// A task log line as written before the glossary rename, in the current
/// form: a `step_budget` field is `step_limit`, a report's `"Delivered"`
/// outcome is `"Completed"`, and a `PassedOn` decision is `Forwarded`. The
/// rename touches no free text: only those keys and those values are
/// rewritten. Current lines are returned unchanged.
fn upgrade_task_json(json : Json) -> Json {
  match json {
    Object(fields) => {
      let upgraded : Map[String, Json] = Map([])
      for key, value in fields {
        let value = upgrade_task_json(value)
        match (key, value) {
          ("step_budget", value) => upgraded["step_limit"] = value
          ("outcome", String("Delivered")) =>
            upgraded[key] = Json::string("Completed")
          ("decision", Array([String("PassedOn"), .. rest])) =>
            upgraded[key] = Json::array([Json::string("Forwarded"), ..rest])
          (key, value) => upgraded[key] = value
        }
      }
      Json::object(upgraded)
    }
    Array(items) => Json::array(items.map(upgrade_task_json))
    json => json
  }
}

///|
/// The log's lines, and whether its last line was cut off.
async fn read_task_lines(path : String) -> (Array[TaskLine], Bool) {
  let text = @fs.read_text(path) catch {
    _ =>
      if @fs.exists(path) {
        raise TaskLogUnreadable(path~)
      } else {
        return ([], false)
      }
  }
  let pieces = text.split("\n").map(line => line.to_owned()).to_array()
  let lines = []
  for piece in pieces[:pieces.length() - 1] {
    if piece.is_blank() {
      continue
    }
    let line : TaskLine = @json.from_json(upgrade_task_json(@json.parse(piece))) catch {
      _ => raise TaskLogUnreadable(path~)
    }
    lines.push(line)
  }
  (lines, !text.is_empty() && !text.has_suffix("\n"))
}

///|
/// The task graph refused a write; nothing was written.
#derive(Debug)
pub(all) suberror TaskRefused {
  TaskRefused(@task.TaskError)
}

///|
/// The task log exists but could not be read, decoded or folded.
#derive(Debug)
pub(all) suberror TaskLogUnreadable {
  TaskLogUnreadable(path~ : String)
}

///|
/// The task log beside the event log at `journal`:
/// `<session dir>/tasks.jsonl`.
pub fn task_log_path(journal : String) -> String {
  match journal.rev_find("/") {
    Some(i) => "\{journal[:i]}/tasks.jsonl"
    None => "tasks.jsonl"
  }
}

///|
/// What went wrong with a task write, in words a controller can show: the
/// graph's own constraint and next step, or the failure as it was raised.
pub fn explain_failure(error : Error) -> String {
  match error {
    TaskRefused(error) =>
      "\{@vocab.Explain::constraint(error)} \{@vocab.Explain::next_step(error)}"
    error => "\{error}"
  }
}
