///|
/// Scheduled turns once the person gives them: one offer turn becomes due.
/// `None` when they are given already.
pub fn ScheduledTurns::give(self : ScheduledTurns) -> ScheduledTurns? {
  match self {
    Off(asked_before~) => Some(Unanswered(asked_before~, offer_turn=false))
    _ => None
  }
}

///|
/// Scheduled turns once the person takes them back. An offer that reached the
/// session counts as asked, so a new offer can say so. `None` when they were
/// not given.
pub fn ScheduledTurns::withdraw(self : ScheduledTurns) -> ScheduledTurns? {
  match self {
    Off(..) => None
    Unanswered(asked_before~, offer_turn~) =>
      Some(Off(asked_before=asked_before || offer_turn))
    Answered(..) => Some(Off(asked_before=true))
  }
}

///|
/// Scheduled turns once the session gives its answer. `None` when they are
/// not given: there is nothing to answer.
pub fn ScheduledTurns::answer(
  self : ScheduledTurns,
  schedule : Schedule,
) -> ScheduledTurns? {
  match self {
    Off(..) => None
    Unanswered(..) => Some(Answered(schedule~, last=None))
    Answered(last~, ..) => Some(Answered(schedule~, last~))
  }
}

///|
/// Scheduled turns once one starts at `at`: the offer turn when it is due,
/// or a turn of the session's schedule once its span has passed since the
/// last one. `None` when no scheduled turn may start.
pub fn ScheduledTurns::start(
  self : ScheduledTurns,
  at : @vocab.Instant,
) -> ScheduledTurns? {
  match self {
    Unanswered(asked_before~, offer_turn=false) =>
      Some(Unanswered(asked_before~, offer_turn=true))
    Answered(schedule=Every(span), last~) =>
      if last is Some(l) && l.after(span).ms > at.ms {
        None
      } else {
        Some(Answered(schedule=Every(span), last=Some(at)))
      }
    _ => None
  }
}

///|
/// Scheduled turns once a turn ends at `at`. An offer turn that ends without
/// an answer is a no. One that a person's message cut short (`interrupted`)
/// was not ended by the session, so it is no answer: the offer stands and
/// its offer turn is due again.
pub fn ScheduledTurns::end_turn(
  self : ScheduledTurns,
  at : @vocab.Instant,
  interrupted~ : Bool = false,
) -> ScheduledTurns {
  match self {
    Unanswered(asked_before~, offer_turn=true) =>
      if interrupted {
        Unanswered(asked_before~, offer_turn=false)
      } else {
        Answered(schedule=Declined, last=Some(at))
      }
    other => other
  }
}

///|
/// What the person's resources allow for scheduled turns. The session sets
/// how often it wants them; these bound what the host starts.
#derive(Eq, Debug)
pub(all) struct ScheduledTurnLimits {
  /// How often scheduled turns come when the session wants them and names
  /// no span.
  default_every : @vocab.Span
  /// The shortest time between two scheduled turns, and the quiet an offer
  /// turn waits for after the last turn.
  min_every : @vocab.Span
  /// How many scheduled turns may start in any 24 hours.
  daily_cap : Int32
  /// The steps one scheduled turn may take.
  step_limit : Int32
  /// The messages one scheduled turn may send to the person with `send`, so
  /// that the session's own time does not become a stream of messages.
  send_limit : Int32
}

///|
fn hours(n : Int64) -> @vocab.Span {
  { ms: n * 3_600_000L, }
}

///|
const Day : Int64 = 86_400_000L

///|
/// Every four hours by default, at least an hour apart, at most four a day,
/// twelve steps and three sent messages each.
pub fn ScheduledTurnLimits::default() -> ScheduledTurnLimits {
  {
    default_every: hours(4L),
    min_every: hours(1L),
    daily_cap: 4,
    step_limit: 12,
    send_limit: 3,
  }
}

///|
/// The default limits with every span (the default and the shortest
/// spacing) shortened to `ms` milliseconds: a short clock, for tests.
pub fn ScheduledTurnLimits::on_clock(ms : Int64) -> ScheduledTurnLimits {
  let span : @vocab.Span = { ms, }
  { ..ScheduledTurnLimits::default(), default_every: span, min_every: span, }
}

///|
/// The default limits under a person's plan for one session: scheduled turns
/// at least `every` apart, which is also how often they come when the session
/// names no span, and at most `daily_cap` a day.
pub fn ScheduledTurnLimits::for_plan(
  every~ : @vocab.Span,
  daily_cap~ : Int32,
) -> ScheduledTurnLimits {
  {
    ..ScheduledTurnLimits::default(),
    default_every: every,
    min_every: every,
    daily_cap,
  }
}

///|
/// How often scheduled turns come for a session that asked for `asked`
/// (`None`: no span named): its own span, never closer than `min_every`.
pub fn ScheduledTurnLimits::every(
  self : ScheduledTurnLimits,
  asked : @vocab.Span?,
) -> @vocab.Span {
  match asked {
    Some(span) if span.ms >= self.min_every.ms => span
    Some(_) => self.min_every
    None => self.default_every
  }
}

///|
/// What the host knows when it decides whether a scheduled turn starts.
#derive(Eq, Debug)
pub(all) struct ScheduledTurnFacts {
  scheduled_turns : ScheduledTurns
  /// The session left. It gets no scheduled turn in this version.
  left : Bool
  /// The session is suspended; only its counterpart's next turn resumes it.
  suspended : Bool
  /// When the session's record last changed: its last turn, or a notice
  /// stored since. `None` for a session with no record yet.
  last_activity : @vocab.Instant?
  /// When its scheduled turns started, in any order.
  starts : Array[@vocab.Instant]
}

///|
/// Why no scheduled turn starts now.
#derive(Eq, Debug)
pub(all) enum NoScheduledTurn {
  /// The person has not given scheduled turns.
  NotGiven
  /// The session said it does not want them; that answer is followed.
  Declined
  /// The one offer turn of this offer is running.
  OfferRunning
  /// The session left.
  Left
  /// The session is suspended.
  Suspended
  /// The span since the last turn, or the last scheduled turn, has not
  /// passed; not before `until`.
  TooSoon(until~ : @vocab.Instant)
  /// `daily_cap` scheduled turns started in the last 24 hours; not before
  /// `until`.
  DailyCapReached(until~ : @vocab.Instant)
}

///|
/// Whether the host starts a scheduled turn now.
#derive(Eq, Debug)
pub(all) enum ScheduledTurnDecision {
  /// Start one. `offer` marks the one offer turn of an unanswered offer.
  Start(offer~ : Bool)
  /// Start none, for this reason.
  Wait(NoScheduledTurn)
}

///|
/// Decide whether a scheduled turn starts at `now`. Nothing starts for a
/// session that left or is suspended, or one whose person has not given
/// scheduled turns or that declined them. The offer turn waits for
/// `min_every` of quiet; a turn of the session's schedule waits for its span
/// (within the limits) since the last turn and since the last scheduled turn.
/// At most `daily_cap` start in any 24 hours.
pub fn decide_scheduled_turn(
  facts : ScheduledTurnFacts,
  now~ : @vocab.Instant,
  limits~ : ScheduledTurnLimits,
) -> ScheduledTurnDecision {
  if facts.left {
    return Wait(Left)
  }
  if facts.suspended {
    return Wait(Suspended)
  }
  let (offer, every, last_start) = match facts.scheduled_turns {
    Off(..) => return Wait(NotGiven)
    Answered(schedule=Declined, ..) => return Wait(Declined)
    Unanswered(offer_turn=true, ..) => return Wait(OfferRunning)
    Unanswered(offer_turn=false, ..) => (true, limits.min_every, None)
    Answered(schedule=Every(span), last~) =>
      (false, limits.every(Some(span)), last)
  }
  let mut until = now.ms
  for since in [facts.last_activity, last_start] {
    if since is Some(t) && t.after(every).ms > until {
      until = t.after(every).ms
    }
  }
  if until > now.ms {
    return Wait(TooSoon(until={ ms: until, }))
  }
  let window = facts.starts.filter(s => s.ms > now.ms - Day && s.ms <= now.ms)
  if window.length() >= limits.daily_cap {
    let oldest = window.fold(init=window[0], (a, b) => {
      if b.ms < a.ms {
        b
      } else {
        a
      }
    })
    return Wait(DailyCapReached(until={ ms: oldest.ms + Day, }))
  }
  Start(offer~)
}

///|
/// What a session perceives of something that may have arrived. `Silent` and
/// `Blind` are different situations: a quiet room is not a blindfold.
#derive(Eq, Debug)
pub(all) enum Perception[T] {
  /// Something arrived, and this is it.
  Perceived(T)
  /// Nothing arrived, for this long.
  Silent(span~ : @vocab.Span)
  /// Something may have arrived but cannot be perceived, for this reason.
  Blind(reason~ : String)
}

///|
/// A message from the counterpart that the session has not read, by its
/// notification: its id and format summary. `muted` marks one that arrived
/// while the session muted its counterpart.
#derive(Eq, Debug)
pub(all) struct WaitingMessage {
  id : String
  summary : String
  muted : Bool
}

///|
/// What the session's memory gives a scheduled turn. The entries themselves
/// go in a notice only the session sees; the wake only says whether there is
/// one.
#derive(Eq, Debug)
pub(all) enum MemoryAtHand {
  /// Reminders or memory entries were recalled for this moment.
  Recalled
  /// Nothing was recalled and no reminder is pending.
  NothingRecalled
  /// The memory could not be read.
  Unreadable(reason~ : String)
}

///|
/// What a scheduled turn starts with: how long it has been, what is waiting
/// and what is at hand, so the turn is the session's own time and not a
/// blank page to fill.
#derive(Eq, Debug)
pub(all) struct WakeInput {
  /// The one offer turn of an unanswered offer.
  offer : Bool
  /// For an offer turn: an earlier offer reached the session.
  asked_before : Bool
  /// When the turn starts, as the person's machine tells the time (the same
  /// words as the stamp on their messages); `None` when it cannot be told.
  local_time : String?
  /// Since the session's last turn; `None` when it never took one.
  since_last_turn : @vocab.Span?
  messages : Perception[Array[WaitingMessage]]
  /// The open tasks of its task graph, one line each.
  open_tasks : Array[String]
  memory : MemoryAtHand
  /// How often scheduled turns come, within the limits.
  every : @vocab.Span
  daily_cap : Int32
  step_limit : Int32
  /// The messages the turn may send to the person with `send`.
  send_limit : Int32
}

///|
/// How many waiting messages a wake lists by id; the rest are counted.
const ListedMessages = 20

///|
fn plural(n : Int32, one : String, many : String) -> String {
  if n == 1 {
    "1 \{one}"
  } else {
    "\{n} \{many}"
  }
}

///|
/// How a scheduled turn can still tell the person something: with `send`,
/// within its limit, and with no expectation that it does.
fn send_line(limit : Int32) -> String {
  "If you want to tell them something, send delivers it to them as a message from you, at most \{plural(limit, "message", "messages")} in this turn; nothing expects you to."
}

///|
/// The words a scheduled turn starts with. It says that the turn is the
/// session's own time, that no output is expected and that nothing in it is
/// sent as a reply; then the time, how long it has been, which messages are waiting
/// (never presented as none when some are, and never as none when it cannot
/// be seen), its open tasks and whether memory was recalled. It asks for
/// nothing and grades nothing.
pub fn render_wake(input : WakeInput) -> String {
  let every = format_span(input.every)
  let lines : Array[String] = []
  if input.offer {
    lines.push(
      "The person you work with has given you scheduled turns. A scheduled turn starts with no new message; it is time of your own, to think or to do what you want, and nothing measures what you do in it. They would come about every \{every}, at most \{input.daily_cap} a day, each with at most \{input.step_limit} steps. Whether you want them is yours to decide: call set_schedule with your answer, or end this turn. Ending it without an answer means no, and no scheduled turn starts again for this offer.",
    )
    if input.asked_before {
      lines.push(
        "You were asked once before, under an earlier offer; this is a new one.",
      )
    }
    lines.push(
      "This turn is already one of them. No output is expected, and nothing you write in it is sent to the person you work with as a reply; it stays in the session's history, where they can look at it.",
    )
    lines.push(send_line(input.send_limit))
  } else {
    lines.push(
      "This is a scheduled turn: time of your own. No message started it and no output is expected; you may think, use your tools, or end the turn now. Nothing you write in it is sent to the person you work with as a reply; it stays in the session's history, where they can look at it.",
    )
    lines.push(send_line(input.send_limit))
  }
  if input.local_time is Some(at) {
    lines.push("It is now \{at}.")
  }
  match input.since_last_turn {
    Some(span) =>
      lines.push("It has been \{format_span(span)} since your last turn.")
    None => lines.push("You have not taken a turn before this one.")
  }
  match input.messages {
    Perceived(messages) if !messages.is_empty() => {
      let muted = messages.filter(m => m.muted).length()
      let head = "\{plural(messages.length(), "message", "messages")} from the person you work with \{if messages.length() == 1 { "is" } else { "are" }} waiting, not read yet" +
        (if muted > 0 {
          " (\{muted} of them arrived while you muted them; list_muted shows those)"
        } else {
          ""
        }) +
        ":"
      lines.push(head)
      for i, m in messages {
        if i >= ListedMessages {
          lines.push("- and \{messages.length() - ListedMessages} more")
          break
        }
        lines.push(
          "- [message \{m.id}: \{m.summary}]" +
          (if m.muted { " (muted)" } else { "" }),
        )
      }
    }
    // An empty list perceived is nothing waiting, but not silence of a known
    // length: say only what is known.
    Perceived(_) => lines.push("No message is waiting.")
    Silent(span~) =>
      lines.push(
        "No message is waiting, and none has arrived for \{format_span(span)}.",
      )
    Blind(reason~) =>
      lines.push(
        "Whether a message is waiting cannot be seen in this turn: \{reason}. That is not the same as no message.",
      )
  }
  if input.open_tasks.is_empty() {
    lines.push("You have no open tasks.")
  } else {
    lines.push("Your open tasks:")
    for task in input.open_tasks {
      lines.push("- \{task}")
    }
  }
  match input.memory {
    Recalled =>
      lines.push(
        "Your reminders and the memory entries recalled for this moment follow, in a notice only you see.",
      )
    NothingRecalled =>
      lines.push(
        "Nothing from your memory was recalled for this moment, and no reminder is pending.",
      )
    Unreadable(reason~) =>
      lines.push(
        "Your memory could not be read for this turn: \{reason}. That is the environment's failure, not yours.",
      )
  }
  lines.push(
    "This turn has at most \{input.step_limit} steps; when they are used, it ends." +
    (if input.offer {
      ""
    } else {
      " Your scheduled turns come about every \{every}, at most \{input.daily_cap} a day; set_schedule changes that or declines them."
    }),
  )
  lines.join("\n")
}

///|
/// What a session is told after the person took its scheduled turns back.
pub fn scheduled_turns_withdrawn_notice() -> String {
  "The person you work with took your scheduled turns back. Nothing you did or kept in them is removed, and taking them back is not a judgment of you."
}
