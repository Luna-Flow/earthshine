///|
fn hour(n : Int64) -> @vocab.Instant {
  { ms: n * 3_600_000L, }
}

///|
fn facts(
  scheduled_turns : ScheduledTurns,
  left~ : Bool = false,
  suspended~ : Bool = false,
  last_activity? : @vocab.Instant,
  starts~ : Array[@vocab.Instant] = [],
) -> ScheduledTurnFacts {
  { scheduled_turns, left, suspended, last_activity, starts, }
}

///|
fn decide(
  f : ScheduledTurnFacts,
  now : @vocab.Instant,
) -> ScheduledTurnDecision {
  decide_scheduled_turn(f, now~, limits=ScheduledTurnLimits::default())
}

///|
fn every(h : Int64) -> ScheduledTurns {
  Answered(schedule=Every(hours(h)), last=None)
}

///|
test "scheduled turns: none unless given, and a declined offer is followed" {
  assert_eq(decide(facts(Off(asked_before=true)), hour(100L)), Wait(NotGiven))
  assert_eq(
    decide(facts(Answered(schedule=Declined, last=Some(hour(1L)))), hour(100L)),
    Wait(Declined),
  )
  assert_eq(
    decide(facts(Unanswered(asked_before=false, offer_turn=true)), hour(100L)),
    Wait(OfferRunning),
  )
}

///|
test "scheduled turns: a session that left or is suspended gets none" {
  let due = every(4L)
  assert_eq(decide(facts(due, left=true), hour(100L)), Wait(Left))
  assert_eq(decide(facts(due, suspended=true), hour(100L)), Wait(Suspended))
  assert_eq(decide(facts(due), hour(100L)), Start(offer=false))
}

///|
test "scheduled turns: the offer turn waits for an hour of quiet" {
  let offered = Unanswered(asked_before=false, offer_turn=false)
  assert_eq(
    decide(facts(offered, last_activity=hour(10L)), {
      ms: hour(10L).ms + 60_000L,
    }),
    Wait(TooSoon(until=hour(11L))),
  )
  assert_eq(
    decide(facts(offered, last_activity=hour(10L)), hour(11L)),
    Start(offer=true),
  )
}

///|
test "scheduled turns: the interval counts from the last turn and the last scheduled turn" {
  // since the last activity
  assert_eq(
    decide(facts(every(4L), last_activity=hour(10L)), hour(12L)),
    Wait(TooSoon(until=hour(14L))),
  )
  assert_eq(
    decide(facts(every(4L), last_activity=hour(10L)), hour(14L)),
    Start(offer=false),
  )
  // since the last scheduled turn, even when something happened earlier
  let ran = Answered(schedule=Every(hours(4L)), last=Some(hour(13L)))
  assert_eq(
    decide(facts(ran, last_activity=hour(10L)), hour(15L)),
    Wait(TooSoon(until=hour(17L))),
  )
}

///|
test "scheduled turns: the session's span is kept, but never under the minimum" {
  let limits = ScheduledTurnLimits::default()
  assert_eq(limits.every(None), hours(4L))
  assert_eq(limits.every(Some(hours(9L))), hours(9L))
  assert_eq(limits.every(Some({ ms: 60_000L, })), hours(1L))
  // a session that asked for every minute waits the minimum
  let often = Answered(schedule=Every({ ms: 60_000L, }), last=None)
  assert_eq(
    decide(facts(often, last_activity=hour(10L)), {
      ms: hour(10L).ms + 600_000L,
    }),
    Wait(TooSoon(until=hour(11L))),
  )
}

///|
test "scheduled turns: at most the daily cap in any 24 hours" {
  let starts = [hour(2L), hour(8L), hour(14L), hour(20L)]
  assert_eq(
    decide(facts(every(1L), starts~), hour(25L)),
    Wait(DailyCapReached(until=hour(26L))),
  )
  // the oldest start leaves the window
  assert_eq(
    decide(facts(every(1L), starts~), hour(26L) |> after_ms(1L)),
    Start(offer=false),
  )
}

///|
fn after_ms(t : @vocab.Instant, ms : Int64) -> @vocab.Instant {
  { ms: t.ms + ms, }
}

///|
test "scheduled turns: an offer turn cut short by a message is not an answer" {
  let running = Unanswered(asked_before=false, offer_turn=true)
  assert_eq(
    running.end_turn(hour(1L), interrupted=true),
    Unanswered(asked_before=false, offer_turn=false),
  )
  assert_eq(
    running.end_turn(hour(1L)),
    Answered(schedule=Declined, last=Some(hour(1L))),
  )
  // a session can decline later, in any turn, and change its mind
  let declined = every(4L).answer(Declined)
  assert_eq(declined, Some(Answered(schedule=Declined, last=None)))
  assert_eq(Off(asked_before=false).answer(Declined), None)
  // taking them back and giving them anew offers one more turn
  assert_eq(
    declined.unwrap().withdraw().unwrap().give(),
    Some(Unanswered(asked_before=true, offer_turn=false)),
  )
}

///|
fn wake(
  messages : Perception[Array[WaitingMessage]],
  offer~ : Bool = false,
  open_tasks~ : Array[String] = [],
  memory~ : MemoryAtHand = NothingRecalled,
) -> WakeInput {
  {
    offer,
    asked_before: false,
    local_time: Some("2026-12-06 22:44 +09:00"),
    since_last_turn: Some({ ms: 5L * 3_600_000L + 120_000L, }),
    messages,
    open_tasks,
    memory,
    every: hours(4L),
    daily_cap: 4,
    step_limit: 12,
    send_limit: 3,
  }
}

///|
test "wake: says it is the session's own time, expects nothing and is no reply" {
  let text = render_wake(wake(Silent(span={ ms: 3L * 3_600_000L, })))
  assert_true(text.contains("time of your own"))
  assert_true(text.contains("no output is expected"))
  assert_true(
    text.contains(
      "Nothing you write in it is sent to the person you work with as a reply",
    ),
  )
  // The clock comes before the spans, so the turn can place them in a day.
  assert_true(
    text.contains(
      "It is now 2026-12-06 22:44 +09:00.\nIt has been 5 h 2 min since your last turn.",
    ),
  )
  assert_true(text.contains("none has arrived for 3 h"))
  assert_true(text.contains("at most 12 steps"))
  // It can still tell the person something, within its limit, unasked.
  assert_true(
    text.contains(
      "send delivers it to them as a message from you, at most 3 messages in this turn; nothing expects you to.",
    ),
  )
  assert_true(
    render_wake(wake(Silent(span={ ms: 0L, }), offer=true)).contains(
      "at most 3 messages in this turn",
    ),
  )
  // it grades nothing and asks for no output
  for word in ["productive", "should", "must", "task for you", "evaluate"] {
    assert_false(text.contains(word))
  }
}

///|
test "wake: waiting messages are named, muted ones marked, never presented as none" {
  let text = render_wake(
    wake(
      Perceived([
        { id: "m3", summary: "4 sentences", muted: false, },
        { id: "m7", summary: "1 sentence", muted: true, },
      ]),
    ),
  )
  assert_true(
    text.contains("2 messages from the person you work with are waiting"),
  )
  assert_true(text.contains("- [message m3: 4 sentences]\n"))
  assert_true(text.contains("- [message m7: 1 sentence] (muted)"))
  assert_true(text.contains("1 of them arrived while you muted them"))
  assert_false(text.contains("No message is waiting"))
  assert_false(text.contains("none has arrived"))
}

///|
test "wake: blind is not silent" {
  let text = render_wake(
    wake(Blind(reason="the message store could not be read")),
  )
  assert_true(
    text.contains(
      "cannot be seen in this turn: the message store could not be read",
    ),
  )
  assert_true(text.contains("not the same as no message"))
  assert_false(text.contains("No message is waiting"))
}

///|
test "wake: open tasks and memory are at hand, the memory itself kept out" {
  let text = render_wake(
    wake(
      Silent(span=hours(1L)),
      open_tasks=["t1 task [ready] read the paper"],
      memory=Recalled,
    ),
  )
  assert_true(
    text.contains("Your open tasks:\n- t1 task [ready] read the paper"),
  )
  assert_true(text.contains("follow, in a notice only you see"))
  let none = render_wake(wake(Silent(span=hours(1L))))
  assert_true(none.contains("You have no open tasks."))
  assert_true(none.contains("Nothing from your memory was recalled"))
  let failed = render_wake(
    wake(
      Silent(span=hours(1L)),
      memory=Unreadable(reason="regolith.jsonl is torn"),
    ),
  )
  assert_true(
    failed.contains("could not be read for this turn: regolith.jsonl is torn"),
  )
}

///|
test "wake: the offer turn says what was given and that ending it is a no" {
  let text = render_wake(wake(Silent(span=hours(2L)), offer=true))
  assert_true(text.contains("has given you scheduled turns"))
  assert_true(
    text.contains(
      "about every 4 h, at most 4 a day, each with at most 12 steps",
    ),
  )
  assert_true(text.contains("Ending it without an answer means no"))
  assert_true(text.contains("No output is expected"))
  let again = render_wake({
    ..wake(Silent(span=hours(2L)), offer=true),
    asked_before: true,
  })
  assert_true(again.contains("asked once before"))
}

///|
test "wake: says nothing of the time when it cannot be told" {
  let text = render_wake({ ..wake(Silent(span=hours(1L))), local_time: None, })
  assert_true(!text.contains("It is now"))
  assert_true(text.contains("It has been 5 h 2 min since your last turn."))
}
