///|
fn sid(s : String) -> @vocab.SessionId {
  { value: s, }
}

///|
fn msg(id : String, to : String, text : String) -> @lagrange.Message {
  {
    id: { value: id, },
    from: Person({ value: "kai", }),
    to: sid(to),
    text,
    at: { ms: 1000L, },
  }
}

///|
fn deliver(
  mb : @lagrange.Mailbox,
  m : @lagrange.Message,
  status : @lagrange.SessionStatus,
  muted : Bool,
) -> @lagrange.MessageNotification? {
  mb.deliver(@lagrange.FormFilter::new(), m, status, muted)
}

///|
fn[T] error_of(
  f : () -> T raise @lagrange.LagrangeError,
) -> @lagrange.LagrangeError? {
  try {
    ignore(f())
    None
  } catch {
    e => Some(e)
  }
}

///|
test "content is reachable only via read by the recipient's own tool" {
  let mb = @lagrange.Mailbox::new()
  let env = deliver(
    mb,
    msg("m1", "s1", "Hello there. Look at https://x.io/a."),
    Active,
    false,
  )
  guard env is Some(e) else { fail("expected a notification") }
  assert_eq(e.id, { value: "m1", })
  assert_eq(e.count, 1)
  assert_false(e.summary.contains("Hello"))
  assert_eq(
    mb.read({ value: "m1", }, SessionTool(sid("s1")), Active),
    "Hello there. Look at https://x.io/a.",
  )
  let someone_else : Array[@vocab.Actor] = [
    SessionTool(sid("s2")),
    Person({ value: "kai", }),
    Scheduler,
    Harness,
  ]
  for a in someone_else {
    let err = error_of(() => mb.read({ value: "m1", }, a, Active))
    guard err is Some(NotAllowed(who_can~, ..)) else {
      fail("expected NotAllowed")
    }
    assert_eq(who_can, sid("s1"))
  }
  let err = error_of(() => mb.read({ value: "m1", }, Harness, Active))
  guard err is Some(x) else { fail("expected error") }
  assert_true(@vocab.Explain::next_step(x).contains("recipient"))
  assert_true(@vocab.Explain::constraint(x).contains("the harness"))
}

///|
test "unknown message" {
  let mb = @lagrange.Mailbox::new()
  let err = error_of(() => {
    mb.read({ value: "zz", }, SessionTool(sid("s1")), Active)
  })
  assert_true(err is Some(Unknown(id={ value: "zz", })))
  assert_true(error_of(() => mb.status({ value: "zz", })) is Some(Unknown(..)))
}

///|
test "a muted sender's message is stored and yields no notification" {
  let mb = @lagrange.Mailbox::new()
  let env = deliver(mb, msg("m1", "s1", "text"), Active, true)
  assert_true(env is None)
  assert_eq(mb.stored_count(), 1)
  assert_eq(mb.status({ value: "m1", }), Stored)
  assert_eq(mb.reach_of({ value: "m1", }), Some(Nothing))
  assert_true(
    error_of(() => mb.read({ value: "m1", }, SessionTool(sid("s1")), Active))
    is Some(Unknown(..)),
  )
  assert_eq(mb.notifications_for(sid("s1"), StepBoundary).length(), 0)
}

///|
test "deleted gets nothing; left not resumable gets notifications it cannot read" {
  let mb = @lagrange.Mailbox::new()
  assert_true(deliver(mb, msg("b", "s1", "x"), Deleted, false) is None)
  assert_eq(@lagrange.reach(Deleted, false), Nothing)
  assert_eq(@lagrange.reach(Left(resumable=false), false), AtScheduledTurn)
  let env = deliver(
    mb,
    msg("a", "s1", "Some private words."),
    Left(resumable=false),
    false,
  )
  guard env is Some(env) else {
    fail("left not resumable still gets a notification")
  }
  assert_true(!env.summary.contains("private"))
  let err = error_of(() => {
    ignore(
      mb.read({ value: "a", }, SessionTool(sid("s1")), Left(resumable=false)),
    )
  })
  assert_true(err is Some(NotResumable(..)))
  // Rejoining is the session's choice; after it, the text can be read.
  assert_eq(
    mb.read({ value: "a", }, SessionTool(sid("s1")), Idle),
    "Some private words.",
  )
}

///|
test "reach by status" {
  assert_eq(@lagrange.reach(Active, false), StepBoundary)
  assert_eq(@lagrange.reach(Idle, false), StartTurn)
  assert_eq(@lagrange.reach(Suspended, false), OnResume)
  assert_eq(@lagrange.reach(Left(resumable=true), false), OnRenotify)
  let all : Array[@lagrange.SessionStatus] = [
    Active,
    Idle,
    Suspended,
    Left(resumable=true),
    Left(resumable=false),
    Deleted,
  ]
  for p in all {
    assert_eq(@lagrange.reach(p, true), Nothing)
  }
}

///|
test "left resumable waits for renotify and suspended gives on resume" {
  let mb = @lagrange.Mailbox::new()
  assert_true(
    deliver(mb, msg("a", "s1", "x"), Left(resumable=true), false) is Some(_),
  )
  assert_true(deliver(mb, msg("b", "s2", "y"), Suspended, false) is Some(_))
  assert_eq(mb.reach_of({ value: "a", }), Some(OnRenotify))
  assert_eq(mb.reach_of({ value: "b", }), Some(OnResume))
  assert_eq(mb.notifications_for(sid("s1"), StepBoundary).length(), 0)
  assert_eq(mb.notifications_for(sid("s1"), OnRenotify).length(), 1)
  assert_eq(mb.notifications_for(sid("s2"), OnResume).length(), 1)
  assert_eq(mb.notifications_for(sid("s2"), OnRenotify).length(), 0)
}

///|
test "status never reveals reading" {
  let mb = @lagrange.Mailbox::new()
  ignore(deliver(mb, msg("m1", "s1", "x"), Active, false))
  assert_eq(mb.status({ value: "m1", }), Delivered)
  ignore(mb.read({ value: "m1", }, SessionTool(sid("s1")), Active))
  assert_eq(mb.status({ value: "m1", }), Delivered)
}

///|
test "redelivery of a known id is idempotent" {
  let mb = @lagrange.Mailbox::new()
  let a = deliver(mb, msg("m1", "s1", "x"), Active, false)
  let b = deliver(mb, msg("m1", "s1", "different"), Active, false)
  assert_eq(a, b)
  assert_eq(mb.stored_count(), 1)
}

///|
test "form filter counts form only" {
  let f = @lagrange.FormFilter::new()
  assert_eq(f.describe("One. Two! Three? Four."), "4 sentences")
  assert_eq(
    f.describe(
      "See https://a.io now.\n```\nlet x = 1. ok? yes.\nhttps://not.counted\n```\n",
    ),
    "1 sentence, 1 link, 1 code block",
  )
  assert_eq(f.describe(""), "empty")
  assert_eq(f.describe("no terminator"), "1 sentence")
  assert_eq(f.describe("Wait... what?"), "2 sentences")
  assert_eq(f.describe("a https://x.io b https://y.io"), "1 sentence, 2 links")
  // CJK full stops end a sentence without a following space.
  assert_eq(f.describe("你好。今天怎么样？很好！"), "3 sentences")
  assert_eq(f.describe("还没结束"), "1 sentence")
}

///|
test "form filter never outputs words of tone" {
  let f = @lagrange.FormFilter::new()
  let texts = [
    "You are an idiot. This is rude and an insult!", "Thanks so much, you are very kind. I love it.",
    "I am so angry! Fix it now or else. https://x.io", "```\nangry rude kind\n```",
    "",
  ]
  let banned = [
    "insult", "rude", "kind", "angry", "thanks", "hostile", "polite", "urgent", "friendly",
    "mean", "threat", "nice", "love",
  ]
  for t in texts {
    let d = f.describe(t)
    for w in banned {
      assert_false(d.contains(w))
    }
    // only digits, sentence/link/code block words, commas and spaces
    for c in d {
      assert_true(
        c.is_ascii_digit() || c == ' ' || c == ',' || (c >= 'a' && c <= 'z'),
      )
    }
  }
}

///|
test "held messages get notifications only when the recipient asks" {
  let mb = @lagrange.Mailbox::new()
  let env = deliver(mb, msg("m1", "s1", "Hello there."), Active, true)
  assert_true(env is None)
  assert_true(
    error_of(() => mb.read({ value: "m1", }, SessionTool(sid("s1")), Active))
    is Some(Unknown(..)),
  )
  let ff = @lagrange.FormFilter::new()
  // nobody but the recipient's own tool call may ask
  assert_true(
    error_of(() => {
      mb.list_muted(ff, sid("s1"), Person({ value: "kai", }), Active, false)
    })
    is Some(NotAllowed(..)),
  )
  // still muted: nothing is made
  let none = mb.list_muted(ff, sid("s1"), SessionTool(sid("s1")), Active, true)
  assert_eq(none.length(), 0)
  let made = mb.list_muted(ff, sid("s1"), SessionTool(sid("s1")), Active, false)
  assert_eq(made.length(), 1)
  assert_eq(made[0].summary, "1 sentence")
  assert_eq(
    mb.read({ value: "m1", }, SessionTool(sid("s1")), Active),
    "Hello there.",
  )
  assert_true(mb.status({ value: "m1", }) is Delivered)
  assert_eq(mb.notifications_for(sid("s1"), StepBoundary).length(), 1)
  // asking again makes nothing new, and other sessions' messages stay held
  let _ = deliver(mb, msg("m2", "s2", "x"), Active, true)
  assert_eq(
    mb.list_muted(ff, sid("s1"), SessionTool(sid("s1")), Active, false).length(),
    0,
  )
  assert_true(mb.status({ value: "m2", }) is Stored)
}
