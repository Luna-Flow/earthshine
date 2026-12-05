///|
fn t(ms : Int64) -> @vocab.Instant {
  { ms, }
}

///|
fn pid(s : String) -> @vocab.PersonId {
  { value: s, }
}

///|
fn sid(s : String) -> @vocab.SessionId {
  { value: s, }
}

///|
fn model(name : String) -> @vocab.Model {
  { endpoint: { value: "ep", }, name, }
}

///|
/// A session with a person as counterpart.
fn personal(status : SessionStatus) -> SessionRecord {
  {
    id: sid("s1"),
    agent: { value: "a", },
    counterpart: Person(pid("ann")),
    person: pid("ann"),
    starter: None,
    created: t(0L),
    models: [],
    status,
    archived: false,
    priority: @vocab.Priority::default(),
    step_limit: Some(10),
    next_model: None,
    memory_file: "s1.mem",
    scheduled_turns: Off(asked_before=false),
  }
}

///|
/// A subagent started by session `boss`, whose person is `ann`.
fn sub(status : SessionStatus) -> SessionRecord {
  {
    ..personal(status),
    id: sid("sub"),
    counterpart: Session(sid("boss")),
    starter: Some(sid("boss")),
  }
}

///|
fn idle() -> SessionStatus {
  Idle(since=t(1L))
}

///|
fn suspended(c : @vocab.SuspendReason) -> SessionStatus {
  Suspended(reason=c, since=t(5L))
}

///|
fn ann() -> @vocab.Actor {
  Person(pid("ann"))
}

///|
fn boss() -> @vocab.Actor {
  SessionTool(sid("boss"))
}

///|
fn resumed(
  step_limit~ : Int32? = None,
  model~ : @vocab.Model? = None,
  approval~ : ResumeApproval? = None,
) -> Event {
  Resumed(at=t(9L), step_limit~, model~, approval~)
}

///|
fn suspend(c : @vocab.SuspendReason) -> Event {
  Suspended(at=t(5L), reason=c)
}

///|
fn left(resumable : Bool) -> Event {
  Left(
    at=t(7L),
    resumable~,
    renotify=[],
    final_message=None,
    final_message_to=Both,
  )
}

///|
fn refused(r : SessionError?) -> Bool {
  r is Some(NotAllowed(..))
}

///|
test "turn events belong to the harness, and only from fitting states" {
  let m = model("m1")
  let r = personal(idle())
  let started = apply(r, TurnStarted(at=t(2L), model=m), Harness)
  assert_eq(started.status, Active(since=t(2L)))
  assert_eq(started.models, [m])
  let ended = apply(started, TurnEnded(at=t(3L)), Harness)
  assert_eq(ended.status, Idle(since=t(3L)))
  // the model is recorded once, in order of first use
  let m2 = model("m2")
  let again = apply(ended, TurnStarted(at=t(4L), model=m), Harness)
  let other = apply(again, TurnEnded(at=t(5L)), Harness)
  let third = apply(other, TurnStarted(at=t(6L), model=m2), Harness)
  assert_eq(third.models, [m, m2])
  // refused actors
  for who in [ann(), boss(), Scheduler, SessionTool(sid("s1"))] {
    assert_true(refused(try_apply(r, TurnStarted(at=t(2L), model=m), who)))
    assert_true(refused(try_apply(started, TurnEnded(at=t(3L)), who)))
  }
  // refused states
  for
    s in [
      suspended(InsufficientResources),
      Left(resumable=false, renotify=[], since=t(1L)),
    ] {
    assert_true(
      try_apply(personal(s), TurnStarted(at=t(2L), model=m), Harness)
      is Some(InvalidTransition(..)),
    )
  }
  assert_true(
    try_apply(r, TurnEnded(at=t(3L)), Harness) is Some(InvalidTransition(..)),
  )
}

///|
test "suspended: scheduler for environment reasons, insufficient resources and step limit" {
  let reasons : Array[@vocab.SuspendReason] = [
    ProviderError(detail="429"),
    InsufficientBalance(endpoint={ value: "ep", }),
    ModelUnavailable(model("m1")),
    InsufficientResources,
    StepLimitReached(used=12),
  ]
  for c in reasons {
    let r = apply(personal(idle()), suspend(c), Scheduler)
    assert_eq(r.status, Suspended(reason=c, since=t(5L)))
    for who in [ann(), boss(), Harness, SessionTool(sid("s1"))] {
      assert_true(refused(try_apply(personal(idle()), suspend(c), who)))
    }
  }
}

///|
test "suspended ManualSuspend: the person behind, never a starting session" {
  let c : @vocab.SuspendReason = ManualSuspend(
    by=pid("ann"),
    reason=Some("rest"),
  )
  // counterpart person
  let r = apply(personal(Active(since=t(1L))), suspend(c), ann())
  assert_eq(r.status, Suspended(reason=c, since=t(5L)))
  // person behind a subagent
  let s = apply(sub(idle()), suspend(c), ann())
  assert_eq(s.status, Suspended(reason=c, since=t(5L)))
  // a starting session trying to suspend its subagent
  assert_true(refused(try_apply(sub(idle()), suspend(c), boss())))
  // the scheduler and the harness cannot put a person's reason
  assert_true(refused(try_apply(sub(idle()), suspend(c), Scheduler)))
  assert_true(refused(try_apply(sub(idle()), suspend(c), Harness)))
  // another person cannot, nor can ann claim another person's name
  let other : @vocab.SuspendReason = ManualSuspend(by=pid("bob"), reason=None)
  assert_true(
    refused(try_apply(personal(idle()), suspend(other), Person(pid("bob")))),
  )
  assert_true(refused(try_apply(personal(idle()), suspend(other), ann())))
  assert_true(
    refused(try_apply(personal(idle()), suspend(c), Person(pid("bob")))),
  )
  // already suspended
  assert_true(
    try_apply(personal(suspended(InsufficientResources)), suspend(c), ann())
    is Some(InvalidTransition(..)),
  )
}

///|
test "resumed from a reason that clears by itself: the scheduler" {
  let reasons : Array[@vocab.SuspendReason] = [
    ProviderError(detail="net"),
    InsufficientBalance(endpoint={ value: "ep", }),
    ModelUnavailable(model("m1")),
    InsufficientResources,
  ]
  for c in reasons {
    let r = apply(personal(suspended(c)), resumed(), Scheduler)
    assert_eq(r.status, Idle(since=t(9L)))
    assert_eq(r.step_limit, Some(10))
    for who in [ann(), boss(), Harness, SessionTool(sid("s1"))] {
      assert_true(refused(try_apply(personal(suspended(c)), resumed(), who)))
    }
  }
  // not suspended
  assert_true(
    try_apply(personal(idle()), resumed(), Scheduler)
    is Some(InvalidTransition(..)),
  )
}

///|
test "resumed from ModelUnavailable on another model: the counterpart" {
  let c : @vocab.SuspendReason = ModelUnavailable(model("m1"))
  let other = Some(model("m2"))
  let r = apply(personal(suspended(c)), resumed(model=other), ann())
  assert_eq(r.status, Idle(since=t(9L)))
  // the starter of a subagent
  let s = apply(sub(suspended(c)), resumed(model=other), boss())
  assert_eq(s.status, Idle(since=t(9L)))
  // the scheduler never moves a session to another model
  assert_true(
    refused(try_apply(personal(suspended(c)), resumed(model=other), Scheduler)),
  )
  assert_true(
    refused(try_apply(sub(suspended(c)), resumed(model=other), Scheduler)),
  )
  // the person behind a subagent is not its counterpart
  assert_true(
    refused(try_apply(sub(suspended(c)), resumed(model=other), ann())),
  )
  // the same model comes back by itself
  let same = apply(
    personal(suspended(c)),
    resumed(model=Some(model("m1"))),
    Scheduler,
  )
  assert_eq(same.status, Idle(since=t(9L)))
}

///|
test "resumed from StepLimitReached: a person counterpart with a new limit" {
  let c : @vocab.SuspendReason = StepLimitReached(used=10)
  let r = apply(personal(suspended(c)), resumed(step_limit=Some(25)), ann())
  assert_eq(r.step_limit, Some(25))
  assert_eq(r.status, Idle(since=t(9L)))
  assert_true(
    try_apply(personal(suspended(c)), resumed(), ann())
    is Some(MissingStepLimit(..)),
  )
  for who in [@vocab.Actor::Scheduler, Harness, boss(), Person(pid("bob"))] {
    assert_true(
      refused(
        try_apply(personal(suspended(c)), resumed(step_limit=Some(25)), who),
      ),
    )
  }
}

///|
test "resumed from StepLimitReached of a subagent: starter with the person's approval" {
  let c : @vocab.SuspendReason = StepLimitReached(used=10)
  let ok : ResumeApproval = { asked_by: sid("boss"), approved_by: pid("ann"), }
  let r = apply(
    sub(suspended(c)),
    resumed(step_limit=Some(5), approval=Some(ok)),
    boss(),
  )
  assert_eq(r.step_limit, Some(5))
  assert_eq(r.status, Idle(since=t(9L)))
  // no approval
  assert_true(
    try_apply(sub(suspended(c)), resumed(step_limit=Some(5)), boss())
    is Some(MissingApproval(..)),
  )
  // an approval from the wrong person or for another asker
  let wrong_person : ResumeApproval = {
    asked_by: sid("boss"),
    approved_by: pid("bob"),
  }
  let wrong_asker : ResumeApproval = {
    asked_by: sid("other"),
    approved_by: pid("ann"),
  }
  for a in [wrong_person, wrong_asker] {
    assert_true(
      try_apply(
        sub(suspended(c)),
        resumed(step_limit=Some(5), approval=Some(a)),
        boss(),
      )
      is Some(MissingApproval(..)),
    )
  }
  // approval but no budget
  assert_true(
    try_apply(sub(suspended(c)), resumed(approval=Some(ok)), boss())
    is Some(MissingStepLimit(..)),
  )
  // other actors are refused even with an approval
  for who in [ann(), Scheduler, Harness, SessionTool(sid("other"))] {
    assert_true(
      refused(
        try_apply(
          sub(suspended(c)),
          resumed(step_limit=Some(5), approval=Some(ok)),
          who,
        ),
      ),
    )
  }
}

///|
test "resumed from ManualSuspend: only the person who suspended it" {
  let c : @vocab.SuspendReason = ManualSuspend(by=pid("ann"), reason=None)
  let r = apply(sub(suspended(c)), resumed(), ann())
  assert_eq(r.status, Idle(since=t(9L)))
  for who in [@vocab.Actor::Scheduler, Harness, boss(), Person(pid("bob"))] {
    assert_true(refused(try_apply(sub(suspended(c)), resumed(), who)))
  }
}

///|
test "left and rejoined: the session itself only" {
  let me : @vocab.Actor = SessionTool(sid("s1"))
  let r = apply(personal(Active(since=t(1L))), left(true), me)
  assert_eq(r.status, Left(resumable=true, renotify=[], since=t(7L)))
  let c = apply(personal(Active(since=t(1L))), left(false), me)
  assert_eq(c.status, Left(resumable=false, renotify=[], since=t(7L)))
  let la : Array[RenotifyCondition] = [
    OnMessage,
    After({ ms: 5L, }),
    At(t(99L)),
  ]
  let e = Event::Left(
    at=t(7L),
    resumable=true,
    renotify=la,
    final_message=Some("bye"),
    final_message_to=Both,
  )
  assert_eq(
    apply(personal(Active(since=t(1L))), e, me).status,
    Left(resumable=true, renotify=la, since=t(7L)),
  )
  // nobody else makes it leave, a person or its starter included
  for who in [ann(), boss(), Scheduler, Harness, SessionTool(sid("other"))] {
    assert_true(
      refused(try_apply(personal(Active(since=t(1L))), left(true), who)),
    )
    assert_true(
      refused(
        try_apply(
          personal(Left(resumable=true, renotify=[], since=t(1L))),
          Rejoined(at=t(8L)),
          who,
        ),
      ),
    )
    assert_true(
      refused(
        try_apply(
          personal(Left(resumable=false, renotify=[], since=t(1L))),
          Rejoined(at=t(8L)),
          who,
        ),
      ),
    )
  }
  // leaving is a tool call, so not while idle or suspended
  assert_true(
    try_apply(personal(idle()), left(true), me) is Some(InvalidTransition(..)),
  )
  assert_true(
    try_apply(
      personal(Suspended(reason=InsufficientResources, since=t(1L))),
      left(true),
      me,
    )
    is Some(InvalidTransition(..)),
  )
  // from a left status it cannot leave again
  assert_true(try_apply(r, left(false), me) is Some(InvalidTransition(..)))
  assert_true(try_apply(c, left(true), me) is Some(InvalidTransition(..)))
  // rejoining: resumable or not, by the session itself
  assert_eq(apply(r, Rejoined(at=t(8L)), me).status, Idle(since=t(8L)))
  assert_eq(apply(c, Rejoined(at=t(8L)), me).status, Idle(since=t(8L)))
  // not from other states
  assert_true(
    try_apply(personal(idle()), Rejoined(at=t(8L)), me)
    is Some(InvalidTransition(..)),
  )
}

///|
test "archive changes only the flag, whatever the status" {
  let states = [
    SessionStatus::Active(since=t(1L)),
    idle(),
    suspended(InsufficientResources),
    Left(resumable=true, renotify=[], since=t(1L)),
    Left(resumable=false, renotify=[], since=t(1L)),
  ]
  for s in states {
    let r = personal(s)
    let a = apply(r, Archived, ann())
    assert_eq(a, { ..r, archived: true, })
    assert_eq(apply(a, Unarchived, ann()), r)
  }
  // a subagent is archived by its starter, not by its person or others
  let a = apply(sub(idle()), Archived, boss())
  assert_true(a.archived)
  assert_true(refused(try_apply(sub(idle()), Archived, ann())))
  assert_true(refused(try_apply(sub(idle()), Archived, Scheduler)))
  assert_true(refused(try_apply(personal(idle()), Archived, boss())))
  assert_true(refused(try_apply(personal(idle()), Archived, Harness)))
  assert_true(refused(try_apply(a, Unarchived, ann())))
}

///|
test "delete: the person behind only, never a session or the harness" {
  let r = apply(personal(idle()), Deleted(at=t(20L), told=true), ann())
  assert_eq(r.status, Deleted(at=t(20L), told=true))
  // the person behind a subagent may delete it; its starter may not
  let s = apply(sub(idle()), Deleted(at=t(20L), told=false), ann())
  assert_eq(s.status, Deleted(at=t(20L), told=false))
  let d : Event = Deleted(at=t(20L), told=false)
  assert_true(refused(try_apply(sub(idle()), d, boss())))
  assert_true(refused(try_apply(sub(idle()), d, SessionTool(sid("sub")))))
  assert_true(refused(try_apply(sub(idle()), d, Harness)))
  assert_true(refused(try_apply(sub(idle()), d, Scheduler)))
  assert_true(refused(try_apply(sub(idle()), d, Person(pid("bob")))))
  // also from a suspended or left session
  assert_eq(
    apply(personal(suspended(InsufficientResources)), d, ann()).status,
    Deleted(at=t(20L), told=false),
  )
  assert_eq(
    apply(personal(Left(resumable=false, renotify=[], since=t(1L))), d, ann()).status,
    Deleted(at=t(20L), told=false),
  )
}

///|
test "a deleted record accepts no event" {
  let dead = personal(Deleted(at=t(20L), told=true))
  let events : Array[(Event, @vocab.Actor)] = [
    (TurnStarted(at=t(21L), model=model("m")), Harness),
    (TurnEnded(at=t(21L)), Harness),
    (suspend(InsufficientResources), Scheduler),
    (resumed(), Scheduler),
    (left(true), SessionTool(sid("s1"))),
    (Rejoined(at=t(21L)), SessionTool(sid("s1"))),
    (Archived, ann()),
    (Unarchived, ann()),
    (Deleted(at=t(21L), told=false), ann()),
    (CounterpartChanged(to=Person(pid("ann")), why=StarterDeleted), Harness),
    (PriorityChanged(to={ rank: 1, }, reason=None), ann()),
  ]
  for pair in events {
    let (e, who) = pair
    assert_true(try_apply(dead, e, who) is Some(AlreadyDeleted(..)))
  }
  // even by an actor who would otherwise be refused
  assert_true(try_apply(dead, Archived, Scheduler) is Some(AlreadyDeleted(..)))
}

///|
test "counterpart change: the harness, for a subagent, via on_starter_gone" {
  let child = sub(idle())
  for why in [StarterDeleted, StarterLeft] {
    let e = on_starter_gone(child, why)
    assert_eq(e, CounterpartChanged(to=Person(pid("ann")), why~))
    let r = apply(child, e, Harness)
    assert_eq(r.counterpart, Person(pid("ann")))
    assert_eq(r.starter, None)
    // now its counterpart, the person, archives it
    assert_true(apply(r, Archived, ann()).archived)
    assert_true(refused(try_apply(r, Archived, boss())))
  }
  let e = on_starter_gone(child, StarterDeleted)
  for who in [ann(), boss(), Scheduler, SessionTool(sid("sub"))] {
    assert_true(refused(try_apply(child, e, who)))
  }
  // a session with a person as counterpart has no starter
  assert_true(
    try_apply(personal(idle()), e, Harness) is Some(InvalidTransition(..)),
  )
}

///|
test "priority: a person" {
  let p : @vocab.Priority = { rank: 3, }
  let e = Event::PriorityChanged(to=p, reason=Some("urgent"))
  assert_eq(apply(personal(idle()), e, ann()).priority, p)
  assert_eq(apply(sub(idle()), e, Person(pid("bob"))).priority, p)
  for who in [boss(), Scheduler, Harness, SessionTool(sid("s1"))] {
    assert_true(refused(try_apply(personal(idle()), e, who)))
  }
}

///|
test "created is not an event on an existing record" {
  assert_true(
    try_apply(personal(idle()), Created(record=personal(idle())), Harness)
    is Some(InvalidTransition(..)),
  )
}

///|
test "fold is deterministic and starts with Created" {
  let m = model("m1")
  let events : Array[(Event, @vocab.Actor)] = [
    (Created(record=personal(idle())), Harness),
    (TurnStarted(at=t(2L), model=m), Harness),
    (suspend(StepLimitReached(used=10)), Scheduler),
    (resumed(step_limit=Some(20)), ann()),
    (Archived, ann()),
    (Deleted(at=t(30L), told=true), ann()),
  ]
  let a = fold(events)
  let b = fold(events)
  assert_eq(a, b)
  assert_eq(a.status, Deleted(at=t(30L), told=true))
  assert_eq(a.step_limit, Some(20))
  assert_eq(a.models, [m])
  assert_true(a.archived)
  // a prefix folds to the matching earlier record
  let early = fold(events[0:3].to_owned())
  assert_eq(
    early.status,
    Suspended(reason=StepLimitReached(used=10), since=t(5L)),
  )
  // the stream must start with Born, by the harness
  assert_true(try_fold([]) is Some(NotCreatedFirst(..)))
  assert_true(
    try_fold([(TurnEnded(at=t(1L)), Harness)]) is Some(NotCreatedFirst(..)),
  )
  assert_true(
    try_fold([(Created(record=personal(idle())), ann())])
    is Some(NotAllowed(..)),
  )
  // an illegal event inside the stream stops the fold
  assert_true(
    try_fold([
      (Created(record=personal(idle())), Harness),
      (left(true), Scheduler),
    ])
    is Some(NotAllowed(..)),
  )
}

///|
test "errors explain: constraint and a concrete next step" {
  let errs : Array[SessionError] = [
    NotAllowed(act="suspend", by=boss(), who_can="person ann"),
    InvalidTransition(act="resume", from=idle()),
    InvalidTransition(act="resume", from=suspended(InsufficientResources)),
    InvalidTransition(
      act="leave",
      from=Left(resumable=false, renotify=[], since=t(1L)),
    ),
    InvalidTransition(act="leave", from=Deleted(at=t(1L), told=false)),
    InvalidTransition(
      act="leave",
      from=Left(resumable=true, renotify=[], since=t(1L)),
    ),
    MissingApproval(act="resume", needed_from=pid("ann")),
    MissingStepLimit(act="resume"),
    NotCreatedFirst(found="end a turn"),
    AlreadyDeleted(session=sid("s1"), act="archive"),
  ]
  for e in errs {
    assert_true(!@vocab.Explain::constraint(e).is_empty())
    assert_true(!@vocab.Explain::next_step(e).is_empty())
    assert_false(@vocab.Explain::constraint(e).contains("\u{2014}"))
    assert_false(@vocab.Explain::next_step(e).contains("\u{2014}"))
  }
  let na : SessionError = NotAllowed(
    act="suspend",
    by=boss(),
    who_can="person ann",
  )
  assert_true(@vocab.Explain::constraint(na).contains("session boss"))
  assert_true(@vocab.Explain::next_step(na).contains("person ann"))
  let ma : SessionError = MissingApproval(act="resume", needed_from=pid("ann"))
  assert_true(@vocab.Explain::next_step(ma).contains("ann"))
}

///|
test "suspension log orders by time, then arrival; drain returns all" {
  let rec = SuspensionLog::new()
  let a = SuspensionEntry::ReminderDue(memory={ value: "m-late", }, at=t(30L))
  let b = SuspensionEntry::JobFinished(
    job={ value: "j1", },
    at=t(10L),
    result="ok",
  )
  let c = SuspensionEntry::JobFinished(
    job={ value: "j2", },
    at=t(10L),
    result="ok",
  )
  let d = SuspensionEntry::PriorityChanged(
    to={ rank: 2, },
    reason=None,
    at=t(20L),
  )
  let e = SuspensionEntry::NotificationArrived(
    id={ value: "e1", },
    from=Person(pid("ann")),
    summary="a note",
    at=t(5L),
  )
  for x in [a, b, c, d, e] {
    rec.add(x)
  }
  assert_eq(rec.length(), 5)
  let all = rec.drain()
  assert_eq(all, [e, b, c, d, a])
  assert_eq(rec.length(), 0)
  assert_eq(rec.drain(), [])
}

///|
test "format_instant and format_span" {
  assert_eq(format_instant(t(0L)), "1970-01-01 00:00 UTC")
  assert_eq(format_instant(t(1700000000000L)), "2023-11-14 22:13 UTC")
  assert_eq(format_instant(t(-60000L)), "1969-12-31 23:59 UTC")
  assert_eq(format_instant(t(951782400000L)), "2000-02-29 00:00 UTC")
  assert_eq(format_span({ ms: 0L, }), "0 s")
  assert_eq(format_span({ ms: 65000L, }), "1 min 5 s")
  assert_eq(format_span({ ms: 3900000L, }), "1 h 5 min")
}

///|
fn notice_for(
  reason : @vocab.SuspendReason,
  entries : Array[SuspensionEntry],
) -> String {
  let rec = SuspensionLog::new()
  for x in entries {
    rec.add(x)
  }
  render_resume(resume_notice(reason, t(0L), t(1700000000000L), rec))
}

///|
test "resume_notice drains the record and carries the attribution" {
  let rec = SuspensionLog::new()
  rec.add(ReminderDue(memory={ value: "m", }, at=t(3L)))
  let n = resume_notice(
    ManualSuspend(by=pid("ann"), reason=None),
    t(1L),
    t(9L),
    rec,
  )
  assert_eq(n.attribution, Person)
  assert_eq(n.entries.length(), 1)
  assert_eq(rec.length(), 0)
  let n2 = resume_notice(InsufficientResources, t(1L), t(9L), rec)
  assert_eq(n2.attribution, Environment)
  assert_eq(n2.entries, [])
}

///|
test "render_resume: times, environment attribution, nothing lost" {
  let reasons : Array[@vocab.SuspendReason] = [
    ProviderError(detail="connection dropped"),
    InsufficientBalance(endpoint={ value: "ep", }),
    ModelUnavailable(model("m1")),
    InsufficientResources,
    StepLimitReached(used=12),
  ]
  for c in reasons {
    let s = notice_for(c, [])
    assert_true(s.contains("1970-01-01 00:00 UTC"))
    assert_true(s.contains("2023-11-14 22:13 UTC"))
    assert_true(s.has_prefix("You were suspended from"))
    assert_true(s.contains("had nothing to do with what you did"))
    assert_true(s.contains("environment"))
    assert_true(s.contains("Nothing of your work was lost."))
  }
  assert_true(
    notice_for(ProviderError(detail="connection dropped"), []).contains(
      "connection dropped",
    ),
  )
  assert_true(notice_for(StepLimitReached(used=12), []).contains("12 steps"))
}

///|
test "render_resume: a manual suspension is not blamed on the environment" {
  let s = notice_for(ManualSuspend(by=pid("ann"), reason=Some("take a rest")), [])
  assert_true(s.contains("Person ann suspended you: take a rest."))
  assert_true(s.contains("It is not counted against you."))
  assert_true(s.contains("Nothing of your work was lost."))
  assert_false(s.contains("the environment"))
  let bare = notice_for(ManualSuspend(by=pid("ann"), reason=None), [])
  assert_true(bare.contains("Person ann suspended you."))
}

///|
test "render_resume: entries in order, overrun labelled, notifications stay notifications" {
  let s = notice_for(InsufficientResources, [
    ReminderDue(memory={ value: "m9", }, at=t(1700000000000L - 1000L)),
    JobOverran(
      job={ value: "j7", },
      at=t(2000L),
      ran={ ms: 3900000L, },
      expected={ ms: 600000L, },
      kept="partial output",
    ),
    NotificationArrived(
      id={ value: "e1", },
      from=Session(sid("boss")),
      summary="a question about the plan",
      at=t(1000L),
    ),
    TaskMoved(
      task={ value: "t3", },
      by=pid("ann"),
      reason=Some("you were suspended"),
      at=t(3000L),
    ),
    ModelChanged(from=model("m1"), to=model("m2"), at=t(4000L)),
    PriorityChanged(to={ rank: 2, }, reason=None, at=t(5000L)),
    JobFinished(job={ value: "j8", }, at=t(6000L), result="done"),
  ])
  let lines = s.split("\n").map(x => x.to_owned()).collect()
  // header, "While you were suspended:", then seven entries
  assert_eq(lines.length(), 9)
  assert_true(lines[1] == "While you were suspended:")
  assert_true(lines[2].contains("message notification e1"))
  assert_true(lines[2].contains("session boss"))
  assert_true(lines[2].contains("a question about the plan"))
  assert_true(lines[3].contains("job j7"))
  assert_true(lines[3].contains("1 h 5 min"))
  assert_true(lines[3].contains("10 min"))
  assert_true(lines[3].contains("environment matter"))
  assert_true(lines[4].contains("moved task t3"))
  assert_true(lines[4].contains("you were suspended"))
  assert_true(lines[5].contains("m1") && lines[5].contains("m2"))
  assert_true(lines[6].contains("priority"))
  assert_true(lines[7].contains("job j8 finished: done"))
  assert_true(lines[8].contains("memory m9"))
  // wording rules
  assert_false(s.contains("\u{2014}"))
  assert_false(s.to_lower().contains("must"))
  assert_false(s.to_lower().contains("fault"))
}

///|
test "render_resume with nothing to report says so" {
  assert_true(
    notice_for(InsufficientResources, []).contains(
      "Nothing else reached you while you were suspended.",
    ),
  )
}

///|
test "model_notice names both models only when they differ" {
  let a = model("m1")
  let b = model("m2")
  assert_eq(model_notice(None, a), None)
  assert_eq(model_notice(Some(a), a), None)
  let n = model_notice(Some(a), b).unwrap()
  assert_true(n.contains("m1") && n.contains("m2"))
  assert_false(n.contains("\u{2014}"))
  assert_false(n.contains("must"))
  // the same name on another endpoint is another model
  let c : @vocab.Model = { endpoint: { value: "other", }, name: "m1", }
  assert_true(model_notice(Some(a), c) is Some(_))
}

///|
test "map_ending: every failure of the environment suspends" {
  assert_eq(map_ending(Completed), Idle)
  assert_eq(
    map_ending(Aborted(reason=Some("careful"))),
    Stopped(reason=Some("careful")),
  )
  assert_eq(map_ending(Aborted(reason=None)), Stopped(reason=None))
  assert_true(map_ending(Failed(RateLimited)) is Suspend(ProviderError(..)))
  assert_eq(
    map_ending(Failed(InsufficientBalance({ value: "ep", }))),
    Suspend(InsufficientBalance(endpoint={ value: "ep", })),
  )
  assert_eq(
    map_ending(Failed(Network("reset"))),
    Suspend(ProviderError(detail="reset")),
  )
  assert_eq(
    map_ending(Failed(ModelUnavailable(model("m1")))),
    Suspend(ModelUnavailable(model("m1"))),
  )
  assert_eq(
    map_ending(Failed(StepLimitReached(40))),
    Suspend(StepLimitReached(used=40)),
  )
  assert_eq(map_ending(Failed(ProgramFault("bug"))), Fault("bug"))
  // every suspending mapping is attributed to the environment
  for
    f in [
      RateLimited,
      InsufficientBalance({ value: "ep", }),
      Network("x"),
      ModelUnavailable(model("m")),
      StepLimitReached(1),
    ] {
    guard map_ending(Failed(f)) is Suspend(c) else { fail("expected suspend") }
    assert_true(c.attribution() is Environment)
  }
}

///|
fn try_apply(r : SessionRecord, e : Event, by : @vocab.Actor) -> SessionError? {
  try {
    ignore(apply(r, e, by))
    None
  } catch {
    err => Some(err)
  }
}

///|
fn try_fold(es : Array[(Event, @vocab.Actor)]) -> SessionError? {
  try {
    ignore(fold(es))
    None
  } catch {
    err => Some(err)
  }
}

///|
test "resuming from a step limit tells the new limit" {
  let rec = SuspensionLog::new()
  let n = resume_notice(
    StepLimitReached(used=40),
    t(1L),
    t(2L),
    rec,
    step_limit=30,
  )
  let text = render_resume(n)
  assert_true(text.contains("40 steps"))
  assert_true(text.contains("30 more"))
}

///|
test "counterpart change: only to the person behind, only from a session" {
  let child = sub(idle())
  let bad : Array[@vocab.Counterpart] = [
    Person(pid("bob")),
    Session(sid("boss")),
    Session(sid("other")),
  ]
  for to in bad {
    let e = Event::CounterpartChanged(to~, why=StarterDeleted)
    assert_true(try_apply(child, e, Harness) is Some(WrongCounterpart(..)))
  }
  // a session whose counterpart is already a person
  let e = CounterpartChanged(to=Person(pid("ann")), why=StarterLeft)
  assert_true(
    try_apply(personal(idle()), e, Harness) is Some(InvalidTransition(..)),
  )
}

///|
test "a step limit is granted only when resuming from a reached step limit" {
  let reasons : Array[(@vocab.SuspendReason, @vocab.Actor)] = [
    (ProviderError(detail="net"), Scheduler),
    (InsufficientBalance(endpoint={ value: "ep", }), Scheduler),
    (ModelUnavailable(model("m1")), Scheduler),
    (InsufficientResources, Scheduler),
    (ManualSuspend(by=pid("ann"), reason=None), ann()),
  ]
  for pair in reasons {
    let (c, who) = pair
    assert_true(
      try_apply(personal(suspended(c)), resumed(step_limit=Some(5)), who)
      is Some(StepLimitNotGrantable(..)),
    )
  }
  // a budget of zero or less is no budget
  let c : @vocab.SuspendReason = StepLimitReached(used=10)
  for b in [0, -3] {
    assert_true(
      try_apply(personal(suspended(c)), resumed(step_limit=Some(b)), ann())
      is Some(MissingStepLimit(..)),
    )
  }
}

///|
test "resuming from an unavailable model fixes the model of the next turn" {
  let a = model("A")
  let b = model("B")
  let c : @vocab.SuspendReason = ModelUnavailable(a)
  let start = fn(m) { TurnStarted(at=t(10L), model=m) }
  // the scheduler resumes it: its model returned
  let back = apply(personal(suspended(c)), resumed(), Scheduler)
  assert_eq(back.next_model, Some(a))
  assert_true(try_apply(back, start(b), Harness) is Some(ModelNotChosen(..)))
  let ran = apply(back, start(a), Harness)
  assert_eq(ran.next_model, None)
  assert_eq(ran.models, [a])
  // the counterpart resumes it on B
  let moved = apply(personal(suspended(c)), resumed(model=Some(b)), ann())
  assert_eq(moved.next_model, Some(b))
  assert_true(try_apply(moved, start(a), Harness) is Some(ModelNotChosen(..)))
  assert_eq(apply(moved, start(b), Harness).next_model, None)
  // a subagent's starter chooses for it
  let sm = apply(sub(suspended(c)), resumed(model=Some(b)), boss())
  assert_eq(sm.next_model, Some(b))
  assert_true(try_apply(sm, start(a), Harness) is Some(ModelNotChosen(..)))
  // other reasons leave the next turn free
  let free = apply(
    personal(suspended(InsufficientResources)),
    resumed(),
    Scheduler,
  )
  assert_eq(free.next_model, None)
  assert_eq(apply(free, start(b), Harness).status, Active(since=t(10L)))
}

///|
test "insufficient resources wording: resources, the framework's shortfall, the order" {
  let s = notice_for(InsufficientResources, [])
  assert_true(s.contains("Resources were insufficient"))
  assert_true(s.contains("The shortfall was the framework's, not yours."))
  assert_true(
    s.contains("sessions later in the order people set are suspended first"),
  )
  assert_false(s.contains("your priority"))
}

///|
test "a resumable session gets a renotify turn and can rejoin" {
  let me : @vocab.Actor = SessionTool(sid("s1"))
  let resumable = SessionStatus::Left(
    resumable=true,
    renotify=[OnMessage],
    since=t(1L),
  )
  let turn = apply(
    personal(resumable),
    TurnStarted(at=t(2L), model=model("m")),
    Harness,
  )
  // it stays left and resumable through the turn
  assert_eq(turn.status, resumable)
  assert_eq(turn.models, [model("m")])
  // only the harness starts it
  for who in [ann(), boss(), Scheduler, me] {
    assert_true(
      refused(
        try_apply(
          personal(resumable),
          TurnStarted(at=t(2L), model=model("m")),
          who,
        ),
      ),
    )
  }
  // the session can rejoin during it
  assert_eq(apply(turn, Rejoined(at=t(3L)), me).status, Idle(since=t(3L)))
  // a turn that ends without rejoining leaves it left and resumable
  assert_eq(apply(turn, TurnEnded(at=t(3L)), Harness).status, resumable)
  // leaving again is refused: it has left already
  assert_true(try_apply(turn, left(true), me) is Some(InvalidTransition(..)))
  // nobody can start a plain turn for a session that left not resumable;
  // only a scheduled turn
  assert_true(
    try_apply(
      personal(Left(resumable=false, renotify=[], since=t(1L))),
      TurnStarted(at=t(2L), model=model("m")),
      Harness,
    )
    is Some(InvalidTransition(..)),
  )
}

///|
test "scheduled turns: only the person gives them, only the session sets its schedule" {
  let me : @vocab.Actor = SessionTool(sid("s1"))
  let not_resumable = SessionStatus::Left(
    resumable=false,
    renotify=[],
    since=t(1L),
  )
  for who in [boss(), Scheduler, Harness, me] {
    assert_true(
      refused(
        try_apply(personal(not_resumable), ScheduledTurnsOffered(at=t(2L)), who),
      ),
    )
  }
  let given = apply(
    personal(not_resumable),
    ScheduledTurnsOffered(at=t(2L)),
    ann(),
  )
  assert_eq(
    given.scheduled_turns,
    Unanswered(asked_before=false, offer_turn=false),
  )
  // nobody but the session sets the schedule
  for who in [ann(), boss(), Scheduler, Harness] {
    assert_true(
      refused(
        try_apply(
          personal(Active(since=t(1L))),
          ScheduleSet(at=t(2L), schedule=Declined),
          who,
        ),
      ),
    )
  }
  // a plain turn still cannot start for a session that left not resumable
  assert_true(
    try_apply(given, TurnStarted(at=t(3L), model=model("m")), Harness)
    is Some(InvalidTransition(..)),
  )
}

///|
test "scheduled turns: one offer turn, ending it unanswered is a no, and a no stands" {
  let not_resumable = SessionStatus::Left(
    resumable=false,
    renotify=[],
    since=t(1L),
  )
  let given = apply(
    personal(not_resumable),
    ScheduledTurnsOffered(at=t(2L)),
    ann(),
  )
  let scheduled = apply(
    given,
    ScheduledTurnStarted(at=t(3L), model=model("m")),
    Harness,
  )
  // a scheduled turn is not rejoining: it stays left through the turn
  assert_eq(scheduled.status, not_resumable)
  assert_true(scheduled_turn_notice(scheduled) is Some(_))
  // only one scheduled turn
  assert_true(
    try_apply(
      scheduled,
      ScheduledTurnStarted(at=t(4L), model=model("m")),
      Harness,
    )
    is Some(NotScheduled(..)),
  )
  let said_no = apply(scheduled, TurnEnded(at=t(4L)), Harness)
  assert_eq(said_no.status, not_resumable)
  assert_eq(
    said_no.scheduled_turns,
    Answered(schedule=Declined, last=Some(t(4L))),
  )
  // a no is never overruled
  assert_true(
    try_apply(
      said_no,
      ScheduledTurnStarted(at=t(99L), model=model("m")),
      Harness,
    )
    is Some(NotScheduled(..)),
  )
  // withdrawing and offering anew allows one more scheduled turn, and says so
  let anew = apply(
    apply(said_no, ScheduledTurnsWithdrawn(at=t(5L)), ann()),
    ScheduledTurnsOffered(at=t(6L)),
    ann(),
  )
  assert_eq(
    anew.scheduled_turns,
    Unanswered(asked_before=true, offer_turn=false),
  )
  let again = apply(
    anew,
    ScheduledTurnStarted(at=t(7L), model=model("m")),
    Harness,
  )
  guard scheduled_turn_notice(again) is Some(text) else {
    fail("the scheduled turn carries a notice")
  }
  assert_true(text.contains("asked once before"))
}

///|
test "scheduled turns: the session's schedule is followed, and it may rejoin or not" {
  let me : @vocab.Actor = SessionTool(sid("s1"))
  let not_resumable = SessionStatus::Left(
    resumable=false,
    renotify=[],
    since=t(1L),
  )
  let scheduled = apply(
    apply(personal(not_resumable), ScheduledTurnsOffered(at=t(2L)), ann()),
    ScheduledTurnStarted(at=t(3L), model=model("m")),
    Harness,
  )
  let every = apply(
    scheduled,
    ScheduleSet(at=t(4L), schedule=Every({ ms: 100L, })),
    me,
  )
  let after_scheduled = apply(every, TurnEnded(at=t(5L)), Harness)
  assert_eq(after_scheduled.status, not_resumable)
  assert_eq(
    after_scheduled.scheduled_turns,
    Answered(schedule=Every({ ms: 100L, }), last=None),
  )
  let first = apply(
    after_scheduled,
    ScheduledTurnStarted(at=t(10L), model=model("m")),
    Harness,
  )
  let suspended_after = apply(first, TurnEnded(at=t(11L)), Harness)
  // not before its schedule comes round
  assert_true(
    try_apply(
      suspended_after,
      ScheduledTurnStarted(at=t(50L), model=model("m")),
      Harness,
    )
    is Some(NotScheduled(..)),
  )
  let second = apply(
    suspended_after,
    ScheduledTurnStarted(at=t(110L), model=model("m")),
    Harness,
  )
  // rejoining is its own choice during the scheduled turn
  assert_eq(apply(second, Rejoined(at=t(111L)), me).status, Idle(since=t(111L)))
  // an idle session's scheduled turn is an ordinary active turn
  let idle_given = apply(
    personal(idle()),
    ScheduledTurnsOffered(at=t(2L)),
    ann(),
  )
  assert_eq(
    apply(idle_given, ScheduledTurnStarted(at=t(3L), model=model("m")), Harness).status,
    Active(since=t(3L)),
  )
}
