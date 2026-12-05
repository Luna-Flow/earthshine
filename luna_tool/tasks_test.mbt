///|
async fn task_call(
  tasks : @luna_tool.Tasks,
  name : String,
  arguments : Json,
) -> (String, Bool, String?) {
  let action = @agent_tool.execute_tool_call(
    @agent_tool.AgentToolCall::from_arguments(name, arguments),
    Tools(tasks.tools()),
  )
  guard action is Respond(output) else { fail("expected a response") }
  (output.content, output.is_error, output.brief)
}

///|
async fn load_tasks(dir : String) -> @luna_tool.Tasks {
  @luna_tool.Tasks::load(dir + "/tasks.jsonl", session="s1", clock=() => 5L)
}

///|
async test "tasks are claimed, evidence saved and reported, and survive a reload" {
  let dir = @fs.tmpdir(prefix="earthshine-tasks-")
  defer @fs.remove(dir, recursive=true)
  let tasks = load_tasks(dir)
  let (text, is_error, _) = task_call(tasks, "add_task", { "title": "survey" })
  assert_false(is_error)
  assert_eq(text, "Added t1. It is ready.")
  let (_, is_error, _) = task_call(tasks, "add_task", {
    "title": "write up",
    "after": ["t1"],
  })
  assert_false(is_error)
  // Evidence needs a task held.
  let (_, is_error, _) = task_call(tasks, "save_evidence", {
    "evidence": "found it",
  })
  assert_true(is_error)
  let (_, is_error, _) = task_call(tasks, "claim", { "task": "t2" })
  assert_true(is_error)
  let (_, is_error, _) = task_call(tasks, "claim", { "task": "t1" })
  assert_false(is_error)
  let (_, is_error, _) = task_call(tasks, "save_evidence", {
    "evidence": "three call sites",
  })
  assert_false(is_error)
  let (_, is_error, _) = task_call(tasks, "report", {
    "outcome": "partial",
    "summary": "surveyed",
  })
  // A partial report names what is unfinished.
  assert_true(is_error)
  let (text, is_error, _) = task_call(tasks, "report", {
    "outcome": "completed",
    "summary": "surveyed",
    "done": ["call sites"],
  })
  assert_false(is_error)
  assert_eq(text, "t1 is closed as completed. Now ready: t2 \"write up\".")
  // Everything is in the log: a fresh load sees the same graph.
  let again = load_tasks(dir)
  assert_eq(again.listing(), tasks.listing())
  assert_eq(
    again.listing(),
    (
      #|t1 task [completed] survey (1 saved)
      #|t2 task [ready] write up (waits on t1)
    ),
  )
}

///|
async test "a decline becomes a request whose answer releases or orphans its dependents" {
  let dir = @fs.tmpdir(prefix="earthshine-tasks-")
  defer @fs.remove(dir, recursive=true)
  let tasks = load_tasks(dir)
  let (text, is_error, brief) = task_call(tasks, "decline", {
    "constraint": "the API has no write access",
    "alternatives": ["read-only report", "ask for a token"],
  })
  assert_false(is_error)
  assert_eq(brief, Some("request r1"))
  assert_true(text.has_prefix("Request r1 is with your counterpart."))
  let _ = task_call(tasks, "add_task", { "title": "use it", "after": ["r1"] })
  let _ = task_call(tasks, "ask", { "question": "Which branch?" })
  let _ = task_call(tasks, "add_task", { "title": "push", "after": ["r3"] })
  assert_eq(
    tasks.listing(),
    (
      #|r1 refusal [waiting for your counterpart's answer] the API has no write access
      #|t2 task [waiting] use it (waits on r1)
      #|r3 question [waiting for your counterpart's answer] Which branch?
      #|t4 task [waiting] push (waits on r3)
    ),
  )
  let notice = tasks.answer("r1", Accept, text=Some("do the read-only report"))
  assert_eq(
    notice,
    (
      #|[request r1 accepted]
      #|Your counterpart accepted your refusal ("the API has no write access").
      #|Their words: do the read-only report
      #|Now ready: t2 "use it".
    ),
  )
  let notice = tasks.answer("r3", Cancel, text=None)
  assert_eq(
    notice,
    (
      #|[request r3 cancelled]
      #|Your counterpart cancelled your question ("Which branch?").
      #|Waiting on it and now orphaned: t4 "push". They stay as they are; you can make them wait on something else with depend, or end them with decline or rescope once you hold them.
    ),
  )
  // A request is answered once, and only requests are answered.
  let second = Some(tasks.answer("r1", Decline, text=None)) catch { _ => None }
  assert_true(second is None)
  let work = Some(tasks.answer("t2", Accept, text=None)) catch { _ => None }
  assert_true(work is None)
  let again = load_tasks(dir)
  assert_eq(again.listing(), tasks.listing())
}

///|
async test "rescope closes the task it names as needs_rescope" {
  let dir = @fs.tmpdir(prefix="earthshine-tasks-")
  defer @fs.remove(dir, recursive=true)
  let tasks = load_tasks(dir)
  let _ = task_call(tasks, "add_task", { "title": "port everything" })
  let (_, is_error, _) = task_call(tasks, "rescope", {
    "proposal": "port the parser only",
    "task": "t1",
  })
  // The task is not held yet.
  assert_true(is_error)
  let _ = task_call(tasks, "claim", { "task": "t1" })
  let (text, is_error, _) = task_call(tasks, "rescope", {
    "proposal": "port the parser only",
    "task": "t1",
  })
  assert_false(is_error)
  assert_true(text.contains("t1 is closed."))
  assert_eq(
    tasks.listing(),
    (
      #|t1 task [needs rescope] port everything
      #|r2 rescope [waiting for your counterpart's answer] port the parser only
    ),
  )
}

///|
async test "a cut-off last line is dropped and the log stays appendable" {
  let dir = @fs.tmpdir(prefix="earthshine-tasks-")
  defer @fs.remove(dir, recursive=true)
  let tasks = load_tasks(dir)
  let _ = task_call(tasks, "add_task", { "title": "one" })
  @fs.write_text(dir + "/tasks.jsonl", "{\"event\":", append=true)
  let again = load_tasks(dir)
  assert_eq(again.listing(), "t1 task [ready] one")
  let _ = task_call(again, "add_task", { "title": "two" })
  let third = load_tasks(dir)
  assert_eq(
    third.listing(),
    (
      #|t1 task [ready] one
      #|t2 task [ready] two
    ),
  )
}

///|
test "the task log sits beside the event log" {
  assert_eq(
    @luna_tool.task_log_path("/s/sessions/abc/luna.jsonl"),
    "/s/sessions/abc/tasks.jsonl",
  )
}

///|
async test "task tool descriptions follow the rules for every tool" {
  let dir = @fs.tmpdir(prefix="earthshine-tasks-")
  defer @fs.remove(dir, recursive=true)
  let tasks = load_tasks(dir)
  let specs = tasks
    .tools()
    .map(tool => {
      let spec : @toolspec.ToolSpec = {
        name: tool.name,
        layer: Task,
        args: [],
        description: tool.description,
        guaranteed: true,
        control: false,
      }
      spec
    })
  let problems = @toolspec.lint(specs).filter(problem => {
    !(problem is GuaranteedToolMissing(..))
  })
  assert_eq(problems, [])
  assert_true(tasks.tools().all(tool => !tool.is_program_callable()))
}
