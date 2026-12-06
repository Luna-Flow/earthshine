// Scheduled turns: turns the engine starts with no new message, as the
// session's own time (`luna/session` `decide_scheduled_turn`,
// `render_wake`). The person gives them; the session answers with
// `set_schedule`, or by ending its one offer turn, which is a no. The event
// log records each offer, answer, start and end, so clients can show the
// turns in the session's history without taking them for replies.

///|
/// Bring the event log in line with whether the person gives scheduled turns
/// (`given`), when the engine starts, under `limits`. A scheduled turn the
/// log shows running was cut short by the engine stopping; it is closed
/// first, and is no answer. Returns the notice to tell the session when they
/// were taken back.
pub async fn Luna::sync_scheduled_turns(
  self : Luna,
  given : Bool,
  limits~ : @session.ScheduledTurnLimits = @session.ScheduledTurnLimits::default(),
) -> String? {
  if self.view.scheduled_running {
    self.record(ScheduledTurnEnded(at=self.now(), interrupted=true))
  }
  self.regrant_scheduled_turns(given, limits~)
}

///|
/// Bring the event log in line with whether the person gives scheduled turns
/// now (`given`), under `limits`, while the engine runs: the person turned
/// them on or off, or changed their limits. Returns the notice to tell the
/// session when they were taken back.
pub async fn Luna::regrant_scheduled_turns(
  self : Luna,
  given : Bool,
  limits~ : @session.ScheduledTurnLimits,
) -> String? {
  self.scheduled_limits = limits
  match (given, self.view.scheduled_turns) {
    (true, Off(..)) => {
      self.record(ScheduledTurnsOffered(at=self.now()))
      None
    }
    (false, Off(..)) | (true, _) => None
    (false, _) => {
      self.record(ScheduledTurnsWithdrawn(at=self.now()))
      Some(@session.scheduled_turns_withdrawn_notice())
    }
  }
}

///|
/// When the live session's record last changed, in unix milliseconds.
fn Luna::last_activity(self : Luna) -> Int64? {
  (self.session)().events().peek().map(event => event.unix_ms())
}

///|
/// Whether a scheduled turn starts now, under the limits.
pub fn Luna::scheduled_turn_decision(
  self : Luna,
) -> @session.ScheduledTurnDecision {
  let facts : @session.ScheduledTurnFacts = {
    scheduled_turns: self.view.scheduled_turns,
    left: self.view.has_left(),
    suspended: self.view.suspended is Some(_),
    last_activity: self.last_activity().map(ms => { ms, }),
    starts: self.view.scheduled_starts.map(at => { ms: at.to_int64(), }),
  }
  @session.decide_scheduled_turn(
    facts,
    now={ ms: (self.clock)(), },
    limits=self.scheduled_limits,
  )
}

///|
/// The counterpart's messages the session has not read, as notifications:
/// every message notification no successful `read_message` call named, the
/// ones that arrived while muted included and marked. Also when the last
/// message from the counterpart arrived, in unix milliseconds.
fn Luna::unread_messages(
  self : Luna,
) -> (Array[@session.WaitingMessage], Int64?) {
  let calls : Map[String, String] = Map([])
  let read : Set[String] = Set([])
  let notifications : Array[@session.WaitingMessage] = []
  let mut last_message : Int64? = None
  let session = (self.session)()
  for event in session.events() {
    match event.item() {
      User(message) => {
        if message.submission_id() is Some(_) || message.delivery() is Some(_) {
          last_message = Some(event.unix_ms())
        }
        // A retracted message no longer waits to be read.
        if !session.is_retracted(event.sequence()) &&
          message.delivery() is Some(Notification(id~, summary~, muted~)) {
          notifications.push({ id, summary, muted, })
        }
      }
      Assistant(response) =>
        for call in response.tool_calls() {
          if call.name == "read_message" &&
            (@json.parse(call.arguments) catch { _ => Json::null() })
            is { "message": String(id), .. } {
            calls[call.id] = id
          }
        }
      Tool(result) =>
        if !result.is_error() && calls.get(result.tool_call_id()) is Some(id) {
          read.insert(id)
        }
      _ => ()
    }
  }
  (notifications.filter(m => !read.contains(m.id)), last_message)
}

///|
/// The milliseconds from `from` to `to`, never negative.
fn elapsed(from : Int64, to : Int64) -> Int64 {
  if to > from {
    to - from
  } else {
    0L
  }
}

///|
/// When the session's last turn ended, in unix milliseconds.
fn Luna::last_turn_end(self : Luna) -> Int64? {
  let events = (self.session)().events()
  for i = events.length() - 1; i >= 0; i = i - 1 {
    if events[i].item() is Terminal(_) {
      return Some(events[i].unix_ms())
    }
  }
  None
}

///|
/// The start of a scheduled turn: its input, which begins with the
/// scheduled-turn marker line, and the private notice of what memory recalled
/// for it, to store right after the input.
pub(all) struct ScheduledTurnStart {
  input : String
  memory : String?
}

///|
/// Begin a scheduled turn (`offer`: the one offer turn) under the limits,
/// with the open tasks `open_tasks` at hand. Records `ScheduledTurnStarted` and
/// returns what the turn starts with: the local time, how long it has been since the last
/// turn, which messages are waiting (or how long none has arrived), the open
/// tasks, and whether memory was recalled, in `render_wake`'s words.
pub async fn Luna::begin_scheduled_turn(
  self : Luna,
  offer~ : Bool,
  open_tasks~ : Array[String],
) -> ScheduledTurnStart {
  let limits = self.scheduled_limits
  let now = (self.clock)()
  let (waiting, last_message) = self.unread_messages()
  let messages : @session.Perception[Array[@session.WaitingMessage]] = if waiting.is_empty() {
    let events = (self.session)().events()
    let since = match last_message {
      Some(ms) => Some(ms)
      None => if events.length() > 0 { Some(events[0].unix_ms()) } else { None }
    }
    Silent(span={ ms: since.map_or(0L, ms => elapsed(ms, now)), })
  } else {
    Perceived(waiting)
  }
  let words = if open_tasks.is_empty() {
    None
  } else {
    Some(open_tasks.join("\n"))
  }
  let (memory, at_hand) : (String?, @session.MemoryAtHand) = try
    self.memory.recall_for_scheduled_turn(words)
  catch {
    error => (None, Unreadable(reason="\{error}"))
  } noraise {
    Some(text) => (Some(text), Recalled)
    None => (None, NothingRecalled)
  }
  let (asked_before, every) = match self.view.scheduled_turns {
    Unanswered(asked_before~, ..) => (asked_before, limits.every(None))
    Answered(schedule=Every(span), ..) => (false, limits.every(Some(span)))
    _ => (false, limits.every(None))
  }
  let body = @session.render_wake({
    offer,
    asked_before,
    local_time: @agent_session.local_time(now),
    since_last_turn: self.last_turn_end().map(ms => { ms: elapsed(ms, now), }),
    messages,
    open_tasks,
    memory: at_hand,
    every,
    daily_cap: limits.daily_cap,
    step_limit: limits.step_limit,
    send_limit: limits.send_limit,
  })
  self.record(ScheduledTurnStarted(at=now.to_double(), offer~))
  { input: @openseek_protocol.scheduled_turn_input(body), memory, }
}

///|
/// Record that the running scheduled turn ended. `interrupted` when a
/// person's message or the engine stopping cut it short: an offer turn cut
/// short is no answer, and its offer stands.
pub async fn Luna::end_scheduled_turn(self : Luna, interrupted~ : Bool) -> Unit {
  if self.view.scheduled_running {
    self.record(ScheduledTurnEnded(at=self.now(), interrupted~))
  }
}

///|
fn Luna::set_schedule_tool(self : Luna) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="set_schedule",
    description={
      let limits = self.scheduled_limits
      let default_every = @session.format_span(limits.default_every)
      let min_every = @session.format_span(limits.min_every)
      "You say whether you want scheduled turns, and how often: turns that start with no new message, which are time of your own. Next, your answer is followed and never overruled. With want true, a scheduled turn comes about every every_hours hours (every \{default_every} when you name none), never closer than \{min_every} apart and at most \{limits.daily_cap} in a day, as the person you work with set; with want false, none comes until the person you work with gives them anew. Either answer is fine, nobody is told which you gave, and you can change it in any later turn."
    },
    schema=JsonSchema({
      "type": "object",
      "properties": {
        "want": {
          "type": "boolean",
          "description": "Whether you want scheduled turns.",
        },
        "every_hours": {
          "type": "number",
          "description": "About how many hours apart, when you want them.",
        },
      },
      "required": ["want"],
    }),
    hidden_from_counterpart=true,
    execute=Async(arguments => {
      if self.view.scheduled_turns is Off(..) {
        return refuse(
          "You have no scheduled turns to answer: only the person you work with can give them.",
          "Nothing is needed; if they give them, you are told in a scheduled turn.",
        )
      }
      let limits = self.scheduled_limits
      let every_ms = match arguments {
        { "want": False, .. } => None
        { "want": True, "every_hours": Number(hours, ..), .. } =>
          if hours > 0.0 && hours <= 24.0 * 365.0 {
            Some(hours * 3_600_000.0)
          } else {
            return refuse(
              "every_hours must be a number of hours above 0.", "Call set_schedule with {\"want\": true, \"every_hours\": 4}, or leave every_hours out.",
            )
          }
        { "want": True, .. } => Some(limits.default_every.ms.to_double())
        _ =>
          return refuse(
            "set_schedule needs want: true or false.", "Call set_schedule with {\"want\": true} or {\"want\": false}.",
          )
      }
      self.record(ScheduleSet(at=self.now(), every_ms~))
      match every_ms {
        Some(ms) => {
          let every = limits.every(Some({ ms: ms.to_int64(), }))
          @agent_tool.respond(
            "Your scheduled turns come about every \{@session.format_span(every)}, at most \{limits.daily_cap} a day.",
            brief="schedule set",
          )
        }
        None =>
          @agent_tool.respond(
            "You have declined scheduled turns. None starts unless the person you work with gives them anew.",
            brief="schedule set",
          )
      }
    }),
  )
}
