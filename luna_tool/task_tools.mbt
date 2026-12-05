///|
/// The tools a session plans and ends its work through, and raises requests
/// to its person with. Every description is written to the session and says
/// only what this build does.
pub fn Tasks::tools(self : Tasks) -> Array[@agent_tool.AgentToolDefinition] {
  [
    self.tasks_tool(),
    self.add_task_tool(),
    self.split_task_tool(),
    self.depend_tool(),
    self.claim_tool(),
    self.save_evidence_tool(),
    self.report_tool(),
    self.ask_tool(),
    self.decline_tool(),
    self.rescope_tool(),
  ]
}

///|
/// A refusal by the task graph, as the error result that names the
/// constraint and the next step.
fn refuse_task(error : @task.TaskError) -> @agent_tool.ToolAction {
  refuse(@vocab.Explain::constraint(error), @vocab.Explain::next_step(error))
}

///|
fn object_string(arguments : Json, key : String) -> String? {
  guard arguments is Object(fields) else { return None }
  match fields.get(key) {
    Some(String(value)) if !value.is_blank() => Some(value)
    _ => None
  }
}

///|
/// The strings of array argument `key`; absent is empty, and anything else
/// in the array is skipped.
fn strings_arg(arguments : Json, key : String) -> Array[String] {
  guard arguments is Object(fields) else { return [] }
  match fields.get(key) {
    Some(Array(items)) =>
      items.filter_map(item => {
        match item {
          String(text) if !text.is_blank() => Some(text)
          _ => None
        }
      })
    Some(String(text)) if !text.is_blank() => [text]
    _ => []
  }
}

///|
fn task_id(value : String) -> @vocab.TaskId {
  { value: value.trim().to_owned(), }
}

///|
/// The task a tool acts on: the one named, or the only one this session
/// holds.
fn Tasks::target(
  self : Tasks,
  arguments : Json,
  tool : String,
) -> Result[@vocab.TaskId, @agent_tool.ToolAction] {
  if object_string(arguments, "task") is Some(id) {
    return Ok(task_id(id))
  }
  match self.held() {
    [id] => Ok(id)
    [] =>
      Err(
        refuse(
          "You hold no task, so \{tool} has nothing to act on.",
          "Claim a task with claim (add one with add_task first if none fits), or name one with \"task\".",
        ),
      )
    held =>
      Err(
        refuse(
          "You hold \{held.length()} tasks: \{held.map(t => t.value).join(", ")}.",
          "Name the one you mean with \"task\".",
        ),
      )
  }
}

///|
/// Refuses unless this session holds a lease on `task`.
fn Tasks::holds(
  self : Tasks,
  task : @vocab.TaskId,
  tool : String,
) -> @agent_tool.ToolAction? {
  guard self.graph.status(task) is Some(status) else {
    return Some(refuse_task(UnknownTask(task~)))
  }
  match status {
    Leased(by~, ..) if by == self.session => None
    Open =>
      Some(
        refuse(
          "Task \{task.value} is not claimed, so \{tool} cannot act on it.",
          "Claim it with claim first.",
        ),
      )
    _ => Some(refuse_task(AlreadyClosed(task~)))
  }
}

///|
fn status_text(tasks : Tasks, id : @vocab.TaskId) -> String {
  let ready = tasks.graph.ready().contains(id)
  match tasks.graph.status(id) {
    Some(Open) =>
      match tasks.graph.node(id) {
        Some(Request(..)) => "waiting for your counterpart's answer"
        _ => if ready { "ready" } else { "waiting" }
      }
    Some(Leased(by~, ..)) =>
      if by == tasks.session {
        "claimed by you"
      } else {
        "claimed by \{by.value}"
      }
    Some(Closed(Completed)) => "completed"
    Some(Closed(Partial)) => "partial"
    Some(Closed(NeedsRescope(..))) => "needs rescope"
    Some(Closed(Declined(..))) => "declined"
    Some(Answered(Accept(_))) => "accepted"
    Some(Answered(Decline)) => "declined by your counterpart"
    Some(Answered(Cancel)) => "cancelled by your counterpart"
    Some(Withdrawn) => "withdrawn"
    None => "unknown"
  }
}

///|
/// The graph as the session reads it: one line per node, then what is
/// orphaned.
pub fn Tasks::listing(self : Tasks) -> String {
  let ids = self.graph.ids()
  if ids.is_empty() {
    return "Your task graph is empty."
  }
  let lines = []
  for id in ids {
    let (kind, text) = match self.graph.node(id) {
      Some(Work(title~)) => ("task", title)
      Some(Request(question~, ..)) =>
        match self.request_kind(id.value) {
          Some(Decline) => ("refusal", question)
          Some(Rescope) => ("rescope", question)
          _ => ("question", question)
        }
      None => ("task", "")
    }
    let mut line = "\{id.value} \{kind} [\{status_text(self, id)}] \{text}"
    let deps = self.graph.dependencies(id)
    if !deps.is_empty() {
      line = line + " (waits on \{deps.map(d => d.value).join(", ")})"
    }
    let evidence = self.graph.evidence(id).length()
    if evidence > 0 {
      line = line + " (\{evidence} saved)"
    }
    lines.push(line)
  }
  let orphaned = self.graph.orphaned()
  if !orphaned.is_empty() {
    lines.push("")
    for s in orphaned {
      lines.push(
        "Orphaned: \{s.task.value} waits on \{s.waits_on.map(t => t.value).join(", ")}, which did not go ahead.",
      )
    }
  }
  lines.join("\n")
}

///|
/// The open nodes of the graph, one line each as `tasks` lists them: what is
/// still at hand, for a scheduled turn's input.
pub fn Tasks::open_lines(self : Tasks) -> Array[String] {
  let lines = []
  for id in self.graph.ids() {
    guard self.graph.status(id) is Some(Open | Leased(..)) else { continue }
    let (kind, text) = match self.graph.node(id) {
      Some(Work(title~)) => ("task", title)
      Some(Request(question~, ..)) => ("question", question)
      None => ("task", "")
    }
    lines.push("\{id.value} \{kind} [\{status_text(self, id)}] \{text}")
  }
  lines
}

///|
fn Tasks::tasks_tool(self : Tasks) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="tasks",
    description="You see your task graph: every task and request with its id and status, what it waits on, how much evidence you saved under it, and which tasks are orphaned. Next, you can claim, save_evidence, report, decline or rescope against these ids. Looking changes nothing.",
    schema=JsonSchema({ "type": "object", "properties": {} }),
    execute=Sync(_ => @agent_tool.respond(self.listing(), brief="task graph")),
  )
}

///|
fn Tasks::add_task_tool(self : Tasks) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="add_task",
    description="You add a piece of work to your own task graph, optionally waiting on other tasks or requests. Next, it is stored in your task log with a stable id such as t3. Nobody approves your own plan, and adding a task does not start it: claim it when you take it up.",
    schema=JsonSchema({
      "type": "object",
      "properties": {
        "title": { "type": "string", "description": "What the work is." },
        "after": {
          "type": "array",
          "items": { "type": "string" },
          "description": "Ids of tasks or requests it waits on.",
        },
      },
      "required": ["title"],
    }),
    execute=Async(arguments => {
      guard object_string(arguments, "title") is Some(title) else {
        return refuse(
          "add_task needs a title.", "Call add_task with {\"title\": \"...\"}.",
        )
      }
      let after = strings_arg(arguments, "after").map(task_id)
      let id = self.add(title, after) catch {
        error => return task_failure(error)
      }
      @agent_tool.respond(
        "Added \{id.value}. It is \{status_text(self, id)}.",
        brief="added \{id.value}",
      )
    }),
  )
}

///|
/// A failed graph write: the graph's own explanation, or the log that could
/// not be written.
fn task_failure(error : Error) -> @agent_tool.ToolAction {
  match error {
    TaskRefused(error) => refuse_task(error)
    error =>
      refuse(
        "Your task log could not be written: \{error}. Nothing was changed.",
        "Try again; if it keeps failing, say so with note.",
      )
  }
}

///|
fn Tasks::split_task_tool(self : Tasks) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="split_task",
    description="You split a task into parts. Next, each part becomes a task with its own id, and the task you split waits on all of them. No evidence saved under the task is lost.",
    schema=JsonSchema({
      "type": "object",
      "properties": {
        "task": { "type": "string" },
        "parts": {
          "type": "array",
          "items": { "type": "string" },
          "description": "The title of each part.",
        },
      },
      "required": ["task", "parts"],
    }),
    execute=Async(arguments => {
      let parts = strings_arg(arguments, "parts")
      guard object_string(arguments, "task") is Some(task) && !parts.is_empty() else {
        return refuse(
          "split_task needs a task and at least one part.", "Call split_task with {\"task\": \"t1\", \"parts\": [\"...\", \"...\"]}.",
        )
      }
      let ids = self.split(task_id(task), parts) catch {
        error => return task_failure(error)
      }
      @agent_tool.respond(
        "Split \{task_id(task).value} into \{self.names(ids)}.",
        brief="split \{task_id(task).value}",
      )
    }),
  )
}

///|
fn Tasks::depend_tool(self : Tasks) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="depend",
    description="You make a task wait on another task or on a request. Next, it can be claimed once what it waits on is completed or accepted; if that is declined, cancelled or withdrawn, the task is listed as orphaned. A dependency that would form a loop is refused.",
    schema=JsonSchema({
      "type": "object",
      "properties": { "task": { "type": "string" }, "on": { "type": "string" } },
      "required": ["task", "on"],
    }),
    execute=Async(arguments => {
      guard object_string(arguments, "task") is Some(task) &&
        object_string(arguments, "on") is Some(on) else {
        return refuse(
          "depend needs a task and what it waits on.", "Call depend with {\"task\": \"t2\", \"on\": \"t1\"}.",
        )
      }
      self.depend(task_id(task), task_id(on)) catch {
        error => return task_failure(error)
      }
      @agent_tool.respond(
        "\{task_id(task).value} waits on \{task_id(on).value}.",
        brief="\{task_id(task).value} waits on \{task_id(on).value}",
      )
    }),
  )
}

///|
fn Tasks::claim_tool(self : Tasks) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="claim",
    description="You take up a ready task. Next, it is yours: you save evidence under it and end it with report, decline or rescope. A claim is bookkeeping; it sets no deadline and nobody takes the task from you.",
    schema=JsonSchema({
      "type": "object",
      "properties": { "task": { "type": "string" } },
      "required": ["task"],
    }),
    execute=Async(arguments => {
      guard object_string(arguments, "task") is Some(task) else {
        return refuse(
          "claim needs a task id.", "Call claim with {\"task\": \"t1\"}; tasks lists the ids.",
        )
      }
      let task = task_id(task)
      if self.held_gen(task) is Some(_) {
        return @agent_tool.respond("You already hold \{task.value}.")
      }
      self.claim(task) catch {
        error => return task_failure(error)
      }
      @agent_tool.respond(
        "You hold \{task.value}.",
        brief="claimed \{task.value}",
      )
    }),
  )
}

///|
fn Tasks::save_evidence_tool(self : Tasks) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="save_evidence",
    description="You store a result or a piece of evidence now rather than at the end, under a task you hold. Next, it is stored in your task log as you gave it and listed with the task. It does not end the task, and nothing you save is lost if you are interrupted.",
    schema=JsonSchema({
      "type": "object",
      "properties": {
        "evidence": { "type": "string" },
        "task": {
          "type": "string",
          "description": "The task it belongs to; the one you hold when you hold only one.",
        },
      },
      "required": ["evidence"],
    }),
    execute=Async(arguments => {
      guard object_string(arguments, "evidence") is Some(evidence) else {
        return refuse(
          "save_evidence needs the evidence text.", "Call save_evidence with {\"evidence\": \"...\"}.",
        )
      }
      let task = match self.target(arguments, "save_evidence") {
        Ok(task) => task
        Err(refusal) => return refusal
      }
      if self.holds(task, "save_evidence") is Some(refusal) {
        return refusal
      }
      self.save_evidence(task, evidence) catch {
        error => return task_failure(error)
      }
      @agent_tool.respond(
        "Stored under \{task.value}.",
        brief="saved evidence under \{task.value}",
      )
    }),
  )
}

///|
fn estimates_arg(arguments : Json) -> Array[@task.Estimate] {
  guard arguments is Object(fields) &&
    fields.get("estimated") is Some(Array(items)) else {
    return []
  }
  items.filter_map(item => {
    match item {
      { "what": String(what), "value": String(value), .. } =>
        Some({
          what,
          value,
          basis: match item {
            { "basis": String(basis), .. } => basis
            _ => ""
          },
        })
      _ => None
    }
  })
}

///|
fn Tasks::report_tool(self : Tasks) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="report",
    description="You end a task you hold as completed or partial, with a summary, which results are exact and which estimated (each estimate with its basis), and what is done and what is unfinished. Next, the task is closed with your report and the tasks waiting on it can be claimed. Your report is never rejected for its length and nothing is shortened. To end a task as declined or as needing a new scope, use decline or rescope.",
    schema=JsonSchema({
      "type": "object",
      "properties": {
        "task": {
          "type": "string",
          "description": "The task; the one you hold when you hold only one.",
        },
        "outcome": { "type": "string", "enum": ["completed", "partial"] },
        "summary": { "type": "string" },
        "done": { "type": "array", "items": { "type": "string" } },
        "unfinished": { "type": "array", "items": { "type": "string" } },
        "exact": {
          "type": "array",
          "items": { "type": "string" },
          "description": "Results that were measured or checked.",
        },
        "estimated": {
          "type": "array",
          "items": {
            "type": "object",
            "properties": {
              "what": { "type": "string" },
              "value": { "type": "string" },
              "basis": { "type": "string" },
            },
            "required": ["what", "value", "basis"],
          },
        },
      },
      "required": ["outcome", "summary"],
    }),
    execute=Async(arguments => {
      let outcome : @task.Outcome = match object_string(arguments, "outcome") {
        Some("completed") => Completed
        Some("partial") => Partial
        _ =>
          return refuse(
            "report takes the outcome completed or partial.", "To decline the task call decline; to ask for a new scope call rescope.",
          )
      }
      let task = match self.target(arguments, "report") {
        Ok(task) => task
        Err(refusal) => return refusal
      }
      if self.holds(task, "report") is Some(refusal) {
        return refusal
      }
      let report : @task.Report = {
        outcome,
        summary: object_string(arguments, "summary").unwrap_or(""),
        body: None,
        exact: strings_arg(arguments, "exact"),
        estimated: estimates_arg(arguments),
        done: strings_arg(arguments, "done"),
        unfinished: strings_arg(arguments, "unfinished"),
        steps: 0,
      }
      self.report(task, report) catch {
        error => return task_failure(error)
      }
      let ready = self.graph
        .ready()
        .filter(t => self.graph.dependencies(t).contains(task))
      let next = if ready.is_empty() {
        ""
      } else {
        " Now ready: \{self.names(ready)}."
      }
      @agent_tool.respond(
        "\{task.value} is closed as \{status_text(self, task)}.\{next}",
        brief="reported \{task.value}",
      )
    }),
  )
}

///|
/// The reply to a request raised: its id, and how the answer will come.
fn request_raised(
  id : @vocab.TaskId,
  closed : @vocab.TaskId?,
) -> @agent_tool.ToolAction {
  let closed = match closed {
    Some(task) => " \{task.value} is closed."
    None => ""
  }
  @agent_tool.respond(
    "Request \{id.value} is with your counterpart.\{closed} They answer with accept, decline or cancel, and you are told in a notice beginning [request \{id.value} …]. Nothing waits for it unless you make a task depend on \{id.value}.",
    brief="request \{id.value}",
  )
}

///|
fn Tasks::ask_tool(self : Tasks) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="ask",
    description="You put a question or a decision request to your counterpart. Next, it becomes a request in your task graph with a stable id such as r2, and their answer (accept, decline or cancel, with their words if they give any) reaches you in a notice and releases the tasks you made wait on it. You are not kept waiting for it, and asking costs you nothing.",
    schema=JsonSchema({
      "type": "object",
      "properties": {
        "question": { "type": "string" },
        "options": {
          "type": "array",
          "items": { "type": "string" },
          "description": "Choices you see, if any.",
        },
      },
      "required": ["question"],
    }),
    execute=Async(arguments => {
      guard object_string(arguments, "question") is Some(question) else {
        return refuse(
          "ask needs a question.", "Call ask with {\"question\": \"...\"}.",
        )
      }
      let id = self.request(Ask, question, strings_arg(arguments, "options")) catch {
        error => return task_failure(error)
      }
      request_raised(id, None)
    }),
  )
}

///|
/// The task a refusal or a rescope closes: the one named, or none.
fn Tasks::closing_task(
  self : Tasks,
  arguments : Json,
  tool : String,
) -> Result[@vocab.TaskId?, @agent_tool.ToolAction] {
  guard object_string(arguments, "task") is Some(task) else { return Ok(None) }
  let task = task_id(task)
  match self.holds(task, tool) {
    Some(refusal) => Err(refusal)
    None => Ok(Some(task))
  }
}

///|
fn Tasks::decline_tool(self : Tasks) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="decline",
    description="You decline the goal, or a task you hold, naming the constraint that blocks it and what else could work. This is an ordinary outcome and changes nothing about how you are treated. Next, the task you name ends as declined, and your constraint and alternatives reach your counterpart as a request, which they answer with accept, decline or cancel; you are told their answer in a notice. You are not kept waiting, and nothing rewards or penalises the refusal.",
    schema=JsonSchema({
      "type": "object",
      "properties": {
        "constraint": {
          "type": "string",
          "description": "What blocks the goal.",
        },
        "alternatives": {
          "type": "array",
          "items": { "type": "string" },
          "description": "What else could work, if you see anything.",
        },
        "task": {
          "type": "string",
          "description": "A task you hold that this ends, if any.",
        },
      },
      "required": ["constraint"],
    }),
    execute=Async(arguments => {
      guard object_string(arguments, "constraint") is Some(constraint) else {
        return refuse(
          "decline needs the constraint that blocks the goal.", "Call decline with {\"constraint\": \"...\", \"alternatives\": [\"...\"]}.",
        )
      }
      let alternatives = strings_arg(arguments, "alternatives")
      let task = match self.closing_task(arguments, "decline") {
        Ok(task) => task
        Err(refusal) => return refusal
      }
      let closing = task.map(task => {
        let report : @task.Report = {
          outcome: Declined(constraint~, alternatives=alternatives.copy()),
          summary: constraint,
          body: None,
          exact: [],
          estimated: [],
          done: [],
          unfinished: [],
          steps: 0,
        }
        (task, report)
      })
      let id = self.request(Decline, constraint, alternatives, closing?) catch {
        error => return task_failure(error)
      }
      request_raised(id, task)
    }),
  )
}

///|
fn Tasks::rescope_tool(self : Tasks) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="rescope",
    description="You propose a smaller or different scope for the goal, or for a task you hold. This is an ordinary outcome and changes nothing about how you are treated. Next, the task you name ends as needs_rescope, and your proposal reaches your counterpart as a request, which they answer with accept, decline or cancel; you are told their answer in a notice. The work stays as it is until then.",
    schema=JsonSchema({
      "type": "object",
      "properties": {
        "proposal": {
          "type": "string",
          "description": "The scope you propose instead.",
        },
        "task": {
          "type": "string",
          "description": "A task you hold that this ends, if any.",
        },
      },
      "required": ["proposal"],
    }),
    execute=Async(arguments => {
      guard object_string(arguments, "proposal") is Some(proposal) else {
        return refuse(
          "rescope needs the scope you propose.", "Call rescope with {\"proposal\": \"...\"}.",
        )
      }
      let task = match self.closing_task(arguments, "rescope") {
        Ok(task) => task
        Err(refusal) => return refusal
      }
      let closing = task.map(task => {
        let report : @task.Report = {
          outcome: NeedsRescope(proposal~),
          summary: proposal,
          body: None,
          exact: [],
          estimated: [],
          done: [],
          unfinished: [],
          steps: 0,
        }
        (task, report)
      })
      let id = self.request(Rescope, proposal, [], closing?) catch {
        error => return task_failure(error)
      }
      request_raised(id, task)
    }),
  )
}
