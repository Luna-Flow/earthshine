///|
/// Tool `subagent`: start a child agent in the background and return at once.
///
/// The child is a background job of the session (see `@agent_subagent`), so
/// the model waits, reads and stops it with the job tools it already knows:
/// `job_wait`, `job_output`, `job_stop`. Nothing holds the turn for the
/// child's lifetime, which may be hours.
pub fn definition(
  launcher : @agent_subagent.Launcher,
  kinds : Array[Kind],
) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="subagent",
    description=(
        #|Start a child agent in the background on a self-contained task and get its
        #|job_id at once; it runs in its own context and session while you keep working.
        #|kind "explore": answers a question about the code with citations; input
        #|{"query": "...", "hints"?: "..."}. kind "review": an advisory audit, input
        #|{"goal": "..."} (the worktree against a goal) or {"base": "<ref>"} (the
        #|base...HEAD diff). kind "worker": makes a change, input {"task": "...",
        #|"context"?: "..."}, plus where, one of: worktree {"name": "<slug>",
        #|"allowed_paths": [...], "base"?: "<commit>"}: it works in a new git worktree
        #|forked from base (default HEAD) and may change only allowed_paths, disjoint from other live
        #|workers'; or directory "<path>": it works in place in that directory below this
        #|checkout (one repository, or one module), which no other live worker's may
        #|overlap, and leaves its change there uncommitted, for you to review and commit.
        #|Separate repositories or modules need no worktree. You get a notice when it ends;
        #|job_wait waits for it, job_output reads its outcome and report (for a worker:
        #|where its change is, and the git that takes it), job_stop stops it. Up to 16
        #|run at once, including workers. Give each a complete brief: it does not see
        #|this conversation.
      ) +
      "\n" +
      step_limits_line(kinds) +
      "\n" +
      rate_limit_line,
    schema=JsonSchema({
      "type": "object",
      "properties": {
        "kind": {
          "type": "string",
          "enum": Json::array(kinds.map(kind => Json::string(kind.name))),
        },
        "input": {
          "type": "object",
          "description": "The child's input, exactly as its kind takes it.",
        },
        "label": {
          "type": "string",
          "description": "A few words naming the task, shown in the jobs panel.",
        },
        "max_steps": {
          "type": "integer",
          "description": "Optional step limit, capped at the kind's own (the default). One step is one model response of the child's.",
        },
        "worktree": worktree_schema,
        "directory": directory_schema,
      },
      "required": ["kind", "input"],
    }),
    execute=Async(arguments => start(launcher, kinds, arguments, launch=Direct)),
    concurrent_safe=true,
  )
}

///|
/// The kinds' step limits, as the tool description states them, so the model
/// can size a task before it starts one.
fn step_limits_line(kinds : Array[Kind]) -> String {
  let limits = kinds.map(kind => "\{kind.name} \{kind.ceiling}").join(", ")
  "Step limits by kind (the default, and the most max_steps can ask for): \{limits}. The child is told how many of its steps remain; job_output shows how many it has taken."
}

///|
/// What starting more children than the model endpoint serves at once does,
/// so the model need not guess at a concurrency limit.
let rate_limit_line : String = "The model endpoint serves a limited number of requests at once, and the engine learns that limit as it goes. A child started beyond it is queued: it starts when room returns, in the order started, and makes no request and uses no steps while it waits. A queued child is not a failure; job_output shows it as queued and job_stop stops it."

///|
/// The sentence a start result adds when the child is queued.
fn queued_note(queued : String?) -> String {
  match queued {
    Some(reason) =>
      " It is queued: \{reason}. It starts by itself when room returns."
    None => ""
  }
}

///|
/// A kind of child this tool starts: its name, its step ceiling, and the
/// check its report must pass to count as captured (the report kept is what
/// the check returns).
pub(all) struct Kind {
  name : String
  ceiling : Int32
  validate : (Json) -> Result[Json, String]
  /// Whether a running child of this kind reads instructions sent to it.
  takes_instructions : Bool
  /// It changes code: a start names where, a worktree of its own (and the
  /// paths it may change there) or a directory of the checkout.
  changes_code : Bool
}

///|
/// What a session that may delegate gives `build_tools`: how to make its
/// launcher over its job runtime, and the kinds the tool offers.
pub(all) struct Subagents {
  launcher : (@bgjobs.BgJobRuntime) -> @agent_subagent.Launcher
  kinds : Array[Kind]
  /// The session's standing goal and baseline for a script's audit, read
  /// when asked: `{goal, sha?, dirty?}`, or null.
  audit_context : () -> Json
  /// Whether a notice in the session's transcript already names job `id`:
  /// its end notice, or one about it from an earlier engine.
  notified : (String) -> Bool
}

///|

///|
/// Start a child for the model (`Direct`) or a script (`Script`): the same
/// checks and launcher either way; the model is told in words how to follow
/// the child up, a script gets `{job_id, session}` in data.
async fn start(
  launcher : @agent_subagent.Launcher,
  kinds : Array[Kind],
  arguments : Json,
  launch~ : @protocol.SubagentLaunch,
) -> @agent_tool.ToolAction {
  guard arguments is { "kind": String(name), "input": Object(_) as input, .. } else {
    return @agent_tool.respond(
      "error: subagent requires a kind and an input object",
      is_error=true,
    )
  }
  guard kinds.iter().find_first(kind => kind.name == name) is Some(kind) else {
    let names = kinds.map(kind => kind.name).join(", ")
    return @agent_tool.respond(
      "error: subagent kind must be one of \{names}, not \{Json(name).stringify()}",
      is_error=true,
    )
  }
  let workplace : @agent_subagent.Workplace? = match
    (kind.changes_code, arguments) {
    (true, { "worktree": _, "directory": _, .. }) =>
      return @agent_tool.respond(
        "error: a \{name} takes a worktree or a directory, not both",
        is_error=true,
      )
    (
      true,
      { "worktree": { "name": String(slug), "allowed_paths": paths, .. }, .. },
    ) if strings(paths) is Some(allowed_paths) =>
      Some(Worktree({ name: slug, allowed_paths, }))
    (true, { "directory": String(path), .. }) if !path.is_blank() =>
      Some(Directory(path))
    (true, _) =>
      return @agent_tool.respond(
        "error: a \{name} needs worktree {\"name\": \"<slug>\", \"allowed_paths\": [\"<path prefix>\", ...]} or directory \"<path>\"",
        is_error=true,
      )
    (false, { "worktree": _, .. } | { "directory": _, .. }) =>
      return @agent_tool.respond(
        "error: only a kind that changes code takes a worktree or a directory; \{name} works in this checkout",
        is_error=true,
      )
    (false, _) => None
  }
  let worktree_base = match arguments {
    { "worktree": { "base": String(base), .. }, .. } => Some(base)
    { "worktree": { "base": _, .. }, .. } =>
      return @agent_tool.respond(
        "error: worktree base must name a commit",
        is_error=true,
      )
    _ => None
  }
  let label = match arguments {
    { "label": String(label), .. } if !label.is_blank() =>
      @agent_tool.brief_line(label, limit=72)
    _ => name
  }
  // Always bounded by the kind's ceiling: an omitted budget is the
  // ceiling, never the engine's own default, which may be far larger.
  let max_steps = match arguments {
    { "max_steps": Number(steps, ..), .. } if steps >= 1.0 &&
      steps < kind.ceiling.to_double() => steps.to_int()
    _ => kind.ceiling
  }
  // What an earlier engine of this session left goes first, so it holds no
  // paths this worker may need, and its result reaches the caller: its job
  // is not this engine's to read.
  let recovered = if workplace is Some(Worktree(_)) {
    launcher.recover()
  } else {
    []
  }
  let left = recovered
    .map(found => {
      "An earlier engine's worker (session \{found.0}) left this: \{@agent_subagent.describe_worktree(found.1)}\n"
    })
    .join("")
  let recovered_data = Json::array(
    recovered.map(found => { "session": found.0, "worktree": found.1.to_json() }),
  )
  let started = launcher.start(
    kind=name,
    input~,
    label~,
    max_steps~,
    launch~,
    validate=kind.validate,
    workplace?,
    worktree_base?,
  )
  // The response below carries what was recovered: from here it is
  // delivered, and a start cut short before here reports it again.
  launcher.reported(recovered.map(found => found.0))
  match started {
    Started(job_id~, session~, queued~) if launch is Script(_) =>
      @agent_tool.respond(
        "\{left}started subagent \{job_id} (\{name}: \{label})\{queued_note(queued)}",
        data={
          "job_id": job_id,
          "session": session,
          "recovered": recovered_data,
          "max_steps": max_steps,
          "queued": match queued {
            Some(reason) => Json::string(reason)
            None => Json::null()
          },
        },
      )
    Started(job_id~, session~, queued~) =>
      @agent_tool.respond(
        (
          $|\{left}Started subagent job \{job_id} (\{name}: \{label}), recording to session \{session}.\{queued_note(queued)}
          $|Step limit: \{max_steps} steps. Subagents running in this session: \{launcher.live()} of at most \{launcher.max_live()}.
          $|It runs in the background; you will get a notice when it ends.
          $|Wait for it: job_wait (job_ids=["\{job_id}"])
          $|Read its outcome and report: job_output (job_id="\{job_id}")
          $|Stop it: job_stop (job_id="\{job_id}")
        ),
        brief="subagent \{name}: \{label}",
        data={
          "job_id": job_id,
          "session": session,
          "recovered": recovered_data,
          "max_steps": max_steps,
          "running": launcher.live(),
          "max_running": launcher.max_live(),
          "queued": match queued {
            Some(reason) => Json::string(reason)
            None => Json::null()
          },
        },
      )
    Busy =>
      @agent_tool.respond(
        "\{left}error: \{launcher.max_live()} subagents are already running; wait for one to end (job_wait) and start this one again. Nothing was started.",
        is_error=true,
        data={ "recovered": recovered_data, "reason": "capacity" },
      )
    WorkersBusy(limit) =>
      @agent_tool.respond(
        "\{left}error: subagent not started: \{limit} workers are already running; wait for one to end (job_wait) and start this one again",
        is_error=true,
        data={ "recovered": recovered_data, "reason": "capacity" },
      )
    Unavailable(reason) =>
      @agent_tool.respond(
        "\{left}error: subagent not started: \{reason}",
        is_error=true,
        data={ "recovered": recovered_data },
      )
  }
}

///|
/// Tool `subagent_send`: give a running subagent a new instruction. The child
/// takes it at its next step, as a user's steering, and adjusts its course.
pub fn send_definition(
  launcher : @agent_subagent.Launcher,
  kinds : Array[Kind],
) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="subagent_send",
    description=(
      $|Send a running subagent (by its job_id) a new instruction, a correction or a
      $|narrower question, as message; it takes it at its next step. Only explore
      $|subagents take instructions.
      $|With wrap_up: true and no message, ask any running subagent to finish now: at
      $|its next step it is told to submit its report with what it has, and its step
      $|limit drops to at most \{@inbox.WrapUpSteps} steps from there. If it still ends
      $|without a report, job_output shows what it saved or last wrote.
    ),
    schema=JsonSchema({
      "type": "object",
      "properties": {
        "job_id": { "type": "string" },
        "message": { "type": "string" },
        "wrap_up": {
          "type": "boolean",
          "description": "Ask it to submit its report now instead of sending a message.",
        },
      },
      "required": ["job_id"],
    }),
    execute=Async(arguments => send(launcher, kinds, arguments)),
    concurrent_safe=true,
  )
}

///|
async fn send(
  launcher : @agent_subagent.Launcher,
  kinds : Array[Kind],
  arguments : Json,
) -> @agent_tool.ToolAction {
  match arguments {
    { "wrap_up": True, "message": String(_), .. } =>
      return @agent_tool.respond(
        "error: subagent_send takes a message or wrap_up, not both; send the message first if it still matters",
        is_error=true,
      )
    { "job_id": String(job_id), "wrap_up": True, .. } =>
      return wrap_up(launcher, job_id)
    _ => ()
  }
  guard arguments is { "job_id": String(job_id), "message": String(text), .. } else {
    return @agent_tool.respond(
      "error: subagent_send requires a job_id and a message, or wrap_up: true",
      is_error=true,
    )
  }
  // A child of a kind that reads no instructions never will: say so, rather
  // than letting the model retry a send that cannot be delivered.
  if launcher.subagent(job_id) is Some(info) &&
    !kinds.any(kind => kind.name == info.kind && kind.takes_instructions) {
    return @agent_tool.respond(
      "error: a \{info.kind} subagent takes no instructions; to have it finish now with what it has, send wrap_up: true; to change its task, stop it (job_stop) and start another with the new brief",
      is_error=true,
    )
  }
  match launcher.send(job_id, text) {
    Sent(receipt~) =>
      @agent_tool.respond(
        "sent to subagent \{job_id}; it takes the instruction at its next step",
        data={ "job_id": job_id, "receipt": receipt },
      )
    NotReady =>
      @agent_tool.respond(
        "error: subagent \{job_id} is still starting and is not taking instructions yet; retry shortly",
        is_error=true,
      )
    Ended =>
      @agent_tool.respond(
        "error: subagent \{job_id} has ended; read its outcome with job_output",
        is_error=true,
      )
    Unknown =>
      @agent_tool.respond(
        "error: no subagent job with id \{job_id}",
        is_error=true,
      )
    Invalid(reason) => @agent_tool.respond("error: \{reason}", is_error=true)
  }
}

///|
/// Ask a running subagent of any kind to finish now with what it has.
async fn wrap_up(
  launcher : @agent_subagent.Launcher,
  job_id : String,
) -> @agent_tool.ToolAction {
  match launcher.wrap_up(job_id) {
    Sent(receipt~) =>
      @agent_tool.respond(
        "asked subagent \{job_id} to wrap up: at its next step it is told to submit its report now, with at most \{@inbox.WrapUpSteps} steps left. Wait for it with job_wait.",
        data={ "job_id": job_id, "receipt": receipt, "wrap_up": true },
      )
    NotReady =>
      @agent_tool.respond(
        "error: subagent \{job_id} is still starting and cannot be asked yet; retry shortly, or stop it with job_stop",
        is_error=true,
      )
    Ended =>
      @agent_tool.respond(
        "error: subagent \{job_id} has ended; read its outcome with job_output",
        is_error=true,
      )
    Unknown =>
      @agent_tool.respond(
        "error: no subagent job with id \{job_id}",
        is_error=true,
      )
    Invalid(reason) => @agent_tool.respond("error: \{reason}", is_error=true)
  }
}

///|
/// The `worktree` argument of a start, for a kind that changes code.
let worktree_schema : Json = {
  "type": "object",
  "description": "A worker's worktree: a short lowercase slug naming it, and the repository-relative path prefixes it may change.",
  "properties": {
    "name": { "type": "string" },
    "base": {
      "type": "string",
      "description": "Start the worktree at this commit. Defaults to HEAD.",
    },
    "allowed_paths": { "type": "array", "items": { "type": "string" } },
  },
  "required": ["name", "allowed_paths"],
}

///|
/// The `directory` argument of a start, for a kind that changes code.
let directory_schema : Json = {
  "type": "string",
  "description": "A worker's directory, below this checkout: one repository or module it works in place, instead of a worktree.",
}

///|
/// `json` as an array of strings, if it is one.
fn strings(json : Json) -> Array[String]? {
  guard json is Array(items) else { return None }
  let found = []
  for item in items {
    guard item is String(text) else { return None }
    found.push(text)
  }
  Some(found)
}
