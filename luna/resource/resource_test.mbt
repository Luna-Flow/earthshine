///|
fn sid(n : String) -> @vocab.SessionId {
  { value: n, }
}

///|
fn jid(n : String) -> @vocab.JobId {
  { value: n, }
}

///|
fn at(ms : Int64) -> @vocab.Instant {
  { ms, }
}

///|
fn sp(ms : Int64) -> @vocab.Span {
  { ms, }
}

///|
fn prio(rank : Int32) -> @vocab.Priority {
  { rank, }
}

///|
test "16 sessions asking against limit 4: admit refuses beyond, nobody dies" {
  let limiter = @resource.Limiter::new({
    start: 4,
    ceiling: 4,
    increase_after: 8,
  })
  let mut admitted = 0
  let mut waiting = 0
  for _ in 0..<16 {
    match @resource.admit(4, 1.0, admitted, 0) {
      Admit => admitted += 1
      Wait(..) => waiting += 1
    }
  }
  assert_eq(admitted, 4)
  assert_eq(waiting, 12)
  // Admitted sessions keep their slots; the refused ones were only asked to wait.
  for _ in 0..<4 {
    assert_true(limiter.try_acquire() is Some(_))
  }
  assert_true(limiter.try_acquire() is None)
  assert_eq(limiter.in_flight, 4)
  // Waking sessions are counted before new ones.
  assert_true(@resource.admit(4, 1.0, 2, 2) is Wait(..))
  assert_true(@resource.admit(4, 2.0, 4, 2) is Admit)
}

///|
test "a 429 halves the limit and successes grow it back to the ceiling" {
  let l = @resource.Limiter::new({ start: 8, ceiling: 8, increase_after: 2, })
  let t1 = l.try_acquire().unwrap()
  l.release(t1, Some(TooMany))
  assert_eq(l.limit, 4)
  let t2 = l.try_acquire().unwrap()
  l.release(t2, Some(TooMany))
  assert_eq(l.limit, 2)
  let t3 = l.try_acquire().unwrap()
  l.release(t3, Some(TooMany))
  assert_eq(l.limit, 1)
  let t4 = l.try_acquire().unwrap()
  l.release(t4, Some(TooMany))
  assert_eq(l.limit, 1)
  for _ in 0..<40 {
    let t = l.try_acquire().unwrap()
    l.release(t, Some(Ok))
  }
  assert_eq(l.limit, 8)
  // A failure that is not a 429 breaks the streak.
  let m = @resource.Limiter::new({ start: 1, ceiling: 4, increase_after: 2, })
  let ticket : @resource.Ticket = { epoch: 0, }
  m.release(ticket, Some(Ok))
  m.release(ticket, Some(Other))
  m.release(ticket, Some(Ok))
  assert_eq(m.limit, 1)
  m.release(ticket, Some(Ok))
  assert_eq(m.limit, 2)
}

///|
test "limit shrinking under in-flight calls cuts none off" {
  let l = @resource.Limiter::new({ start: 4, ceiling: 4, increase_after: 8, })
  let ts = Array::makei(4, fn(_) { l.try_acquire().unwrap() })
  l.release(ts[0], Some(TooMany))
  assert_eq(l.limit, 2)
  assert_eq(l.in_flight, 3)
  assert_true(l.try_acquire() is None)
  assert_eq(l.free_slots(), 0)
  l.release(ts[1], Some(Ok))
  l.release(ts[2], Some(Ok))
  assert_true(l.try_acquire() is Some(_))
}

///|
test "four concurrent 429s halve once, not four times" {
  let l = @resource.Limiter::new({ start: 16, ceiling: 16, increase_after: 8, })
  let ts = Array::makei(4, fn(_) { l.try_acquire().unwrap() })
  for t in ts {
    l.release(t, Some(TooMany))
  }
  assert_eq(l.limit, 8)
  // A call that started after the decrease and gets a 429 halves again.
  let t = l.try_acquire().unwrap()
  l.release(t, Some(TooMany))
  assert_eq(l.limit, 4)
}

///|
test "a release without a response leaves the limit and streak alone" {
  let l = @resource.Limiter::new({ start: 4, ceiling: 8, increase_after: 2, })
  let a = l.try_acquire().unwrap()
  l.release(a, Some(Ok))
  let b = l.try_acquire().unwrap()
  l.release(b, None)
  assert_eq(l.limit, 4)
  assert_eq(l.in_flight, 0)
  // The streak survived: one more Ok completes the pair.
  let c = l.try_acquire().unwrap()
  l.release(c, Some(Ok))
  assert_eq(l.limit, 5)
}

///|
test "lower priority is suspended first and the most recently admitted among equals" {
  let claimants : Array[@resource.Claimant] = [
    { id: sid("a"), priority: prio(1), admitted: at(10L), },
    { id: sid("b"), priority: prio(5), admitted: at(20L), },
    { id: sid("c"), priority: prio(5), admitted: at(30L), },
    { id: sid("d"), priority: prio(1), admitted: at(40L), },
  ]
  assert_eq(@resource.to_suspend(claimants, 4), [])
  assert_eq(@resource.to_suspend(claimants, 3), [sid("c")])
  assert_eq(@resource.to_suspend(claimants, 2), [sid("c"), sid("b")])
  assert_eq(@resource.to_suspend(claimants, 1), [sid("c"), sid("b"), sid("d")])
}

///|
test "resume order is priority, then the order they were suspended" {
  let suspended : Array[@resource.SuspendedSession] = [
    { id: sid("a"), priority: prio(5), suspended_at: at(10L), },
    { id: sid("b"), priority: prio(1), suspended_at: at(30L), },
    { id: sid("c"), priority: prio(5), suspended_at: at(5L), },
    { id: sid("d"), priority: prio(1), suspended_at: at(20L), },
  ]
  assert_eq(@resource.resume_order(suspended, 4), [
    sid("d"),
    sid("b"),
    sid("c"),
    sid("a"),
  ])
  assert_eq(@resource.resume_order(suspended, 3), [sid("d"), sid("b"), sid("c")])
  assert_eq(@resource.resume_order(suspended, 0), [])
}

///|
let params : @resource.RetryParams = {
  attempts: 4,
  base: { ms: 1000L, },
  cap: { ms: 5000L, },
}

///|
let ep : @vocab.EndpointId = { value: "proxy", }

///|
test "402 suspends at once with InsufficientBalance" {
  assert_eq(
    @resource.decide(params, ep, 0, 402, None, 0.5),
    Suspend(InsufficientBalance(endpoint=ep)),
  )
}

///|
test "429 and 5xx back off with full jitter up to the cap, then suspend" {
  assert_eq(
    @resource.decide(params, ep, 0, 429, None, 0.5),
    RetryAfter(sp(500L)),
  )
  assert_eq(
    @resource.decide(params, ep, 1, 503, None, 1.0),
    RetryAfter(sp(2000L)),
  )
  assert_eq(
    @resource.decide(params, ep, 2, 500, None, 1.0),
    RetryAfter(sp(4000L)),
  )
  // The last allowed attempt failed: suspend, a provider error.
  assert_true(
    @resource.decide(params, ep, 3, 429, None, 0.1)
    is Suspend(ProviderError(..)),
  )
  // The cap holds for large attempts.
  let wide : @resource.RetryParams = { ..params, attempts: 100, }
  assert_eq(
    @resource.decide(wide, ep, 40, 429, None, 1.0),
    RetryAfter(sp(5000L)),
  )
  assert_eq(
    @resource.decide(params, ep, 0, 400, None, 0.5),
    NotRetryable(status=400),
  )
}

///|
test "Retry-After is a lower bound on backoff" {
  assert_eq(
    @resource.decide(params, ep, 0, 429, Some(sp(7000L)), 0.0),
    RetryAfter(sp(7000L)),
  )
  assert_eq(
    @resource.decide(params, ep, 2, 429, Some(sp(100L)), 1.0),
    RetryAfter(sp(4000L)),
  )
}

///|
let machine : @resource.Machine = {
  cores: 16,
  mem_mb: 32000,
  reserve_cores: 2,
  reserve_mem_mb: 4000,
}

///|
fn req(
  id : String,
  rank : Int32,
  class : @resource.JobClass,
  arrived : Int64,
  mem_mb~ : Int32 = 1000,
  estimate~ : Int64 = 60000L,
) -> @resource.JobRequest {
  {
    id: jid(id),
    session: sid("s-" + id),
    priority: prio(rank),
    class,
    mem_mb,
    estimate: sp(estimate),
    arrived: at(arrived),
  }
}

///|
fn free(cores : Double, mem : Int32) -> @resource.Measured {
  { free_cores: cores, free_mem_mb: mem, }
}

///|
fn not_suspended(_ : @vocab.SessionId) -> Bool {
  false
}

///|
let person : @vocab.PersonId = { value: "p", }

///|
test "a wide build never exceeds measured free minus reserve" {
  let jobs = @resource.Jobs::new(machine)
  jobs.submit(req("wide", 1, Parallel(width=10), 0L))
  // 10 free, reserve 2: only 8 are usable.
  assert_eq(jobs.step(machine, free(10.0, 20000), not_suspended, at(0L)), [])
  assert_eq(jobs.state(jid("wide")), Some(Queued))
  // Memory: 20000 free, reserve 4000 leaves 16000; the job needs 17000.
  let big = @resource.Jobs::new(machine)
  big.submit(req("big", 1, Parallel(width=2), 0L, mem_mb=17000))
  assert_eq(big.step(machine, free(16.0, 20000), not_suspended, at(0L)), [])
  // Enough room: starts with --jobs 10.
  assert_eq(jobs.step(machine, free(12.0, 20000), not_suspended, at(1L)), [
    Start(job=jid("wide"), jobs_flag=Some(10)),
  ])
  // Two builds in one round together stay within the room.
  let two = @resource.Jobs::new(machine)
  two.submit(req("x", 1, Parallel(width=6), 0L))
  two.submit(req("y", 1, Parallel(width=6), 1L))
  assert_eq(two.step(machine, free(10.0, 20000), not_suspended, at(2L)), [
    Start(job=jid("x"), jobs_flag=Some(6)),
  ])
}

///|
test "submit refuses too wide, duplicate; finish refuses unknown and unstarted" {
  let jobs = @resource.Jobs::new(machine)
  assert_true(
    refused(() => jobs.submit(req("w", 1, Parallel(width=15), 0L)))
    is Some(TooWide(asked=15, available=14, ..)),
  )
  assert_true(
    refused(() => jobs.submit(req("m", 1, Immediate, 0L, mem_mb=40000)))
    is Some(TooWide(..)),
  )
  jobs.submit(req("a", 1, Immediate, 0L))
  assert_true(
    refused(() => jobs.submit(req("a", 1, Immediate, 1L)))
    is Some(DuplicateJob(..)),
  )
  assert_true(
    refused(() => jobs.finish(jid("a"), at(0L))) is Some(NotRunning(..)),
  )
  assert_true(
    refused(() => jobs.finish(jid("zz"), at(0L))) is Some(UnknownJob(..)),
  )
  let _ = jobs.step(machine, free(8.0, 8000), not_suspended, at(0L))
  jobs.finish(jid("a"), at(5L))
  assert_eq(jobs.state(jid("a")), None)
}

///|
test "an exclusive job drains the machine, blocks lower priority, then runs alone" {
  let jobs = @resource.Jobs::new(machine)
  let m = free(14.0, 28000)
  jobs.submit(req("run", 5, Parallel(width=2), 0L))
  assert_eq(jobs.step(machine, m, not_suspended, at(0L)), [
    Start(job=jid("run"), jobs_flag=Some(2)),
  ])
  jobs.submit(req("ex", 3, Exclusive(approved_by=person), 1L))
  jobs.submit(req("low", 9, Parallel(width=2), 2L))
  jobs.submit(req("quick", 9, Immediate, 3L))
  // A higher-priority job ahead of the exclusive one goes first; the
  // exclusive one waits, and lower priority jobs do not start ahead of it.
  jobs.submit(req("high", 1, Parallel(width=2), 4L))
  assert_eq(jobs.step(machine, m, not_suspended, at(10L)), [
    Start(job=jid("high"), jobs_flag=Some(2)),
  ])
  assert_eq(jobs.state(jid("ex")), Some(Queued))
  assert_eq(jobs.state(jid("low")), Some(Queued))
  assert_eq(jobs.state(jid("quick")), Some(Queued))
  // Running jobs must drain first.
  assert_eq(jobs.step(machine, m, not_suspended, at(20L)), [])
  jobs.finish(jid("high"), at(30L))
  assert_eq(jobs.step(machine, m, not_suspended, at(30L)), [])
  jobs.finish(jid("run"), at(40L))
  assert_eq(jobs.step(machine, m, not_suspended, at(40L)), [
    Start(job=jid("ex"), jobs_flag=None),
  ])
  // Nothing starts while it runs.
  assert_eq(jobs.step(machine, m, not_suspended, at(50L)), [])
  assert_eq(jobs.state(jid("low")), Some(Queued))
  assert_eq(jobs.state(jid("quick")), Some(Queued))
  jobs.finish(jid("ex"), at(60L))
  let started = jobs.step(machine, m, not_suspended, at(60L))
  assert_eq(started, [
    Start(job=jid("low"), jobs_flag=Some(2)),
    Start(job=jid("quick"), jobs_flag=None),
  ])
}

///|
test "pausing lower-priority parallel jobs when a higher one does not fit" {
  let jobs = @resource.Jobs::new(machine)
  jobs.submit(req("l1", 9, Parallel(width=4), 0L, estimate=10000L))
  jobs.submit(req("l2", 7, Parallel(width=4), 1L, estimate=10000L))
  let _ = jobs.step(machine, free(14.0, 28000), not_suspended, at(0L))
  // Now 6 cores are free after the reserve; a width-8 job of higher priority
  // arrives and needs 2 more.
  jobs.submit(req("h", 1, Parallel(width=8), 5L))
  let acts = jobs.step(machine, free(8.0, 24000), not_suspended, at(4000L))
  // Only the lowest priority job is paused: freeing 4 covers the shortfall of 2.
  assert_eq(acts, [Pause(job=jid("l1")), Start(job=jid("h"), jobs_flag=Some(8))])
  // The estimate clock stopped at 4000 ms of running.
  assert_eq(jobs.state(jid("l1")), Some(Paused(elapsed=sp(4000L))))
  // Long after, still no callback for the paused job; l2 (running since 0) is past it.
  let later = jobs.step(machine, free(2.0, 20000), not_suspended, at(20000L))
  assert_eq(later, [
    CallBack(job=jid("l2"), ran=sp(20000L), expected=sp(10000L)),
  ])
  assert_eq(jobs.state(jid("l1")), Some(Paused(elapsed=sp(4000L))))
  // Room returns: the paused job resumes and its clock restarts from 4000.
  jobs.finish(jid("h"), at(21000L))
  assert_eq(jobs.step(machine, free(12.0, 24000), not_suspended, at(21000L)), [
    Resume(job=jid("l1")),
  ])
  assert_eq(
    jobs.state(jid("l1")),
    Some(Running(started=at(21000L), elapsed=sp(4000L))),
  )
  // 6 s later it has run 10 s; one more second makes it overrun.
  assert_eq(jobs.step(machine, free(12.0, 24000), not_suspended, at(27000L)), [])
  assert_eq(jobs.step(machine, free(12.0, 24000), not_suspended, at(27001L)), [
    CallBack(job=jid("l1"), ran=sp(10001L), expected=sp(10000L)),
  ])
}

///|
test "a paused job resumes although a queued higher job is blocked on memory" {
  let m : @resource.Machine = {
    cores: 12,
    mem_mb: 1000,
    reserve_cores: 2,
    reserve_mem_mb: 0,
  }
  let jobs = @resource.Jobs::new(m)
  jobs.submit(req("p1", 9, Parallel(width=4), 0L, mem_mb=600))
  let _ = jobs.step(m, free(10.0, 1000), not_suspended, at(0L))
  jobs.submit(req("h1", 1, Parallel(width=8), 1L, mem_mb=100))
  let acts = jobs.step(m, free(6.0, 400), not_suspended, at(10L))
  assert_eq(acts, [
    Pause(job=jid("p1")),
    Start(job=jid("h1"), jobs_flag=Some(8)),
  ])
  jobs.finish(jid("h1"), at(20L))
  // h2 does not fit memory (paused p1 still holds 600 of 1000).
  jobs.submit(req("h2", 1, Parallel(width=2), 21L, mem_mb=600))
  let acts = jobs.step(m, free(10.0, 400), not_suspended, at(30L))
  // p1 must resume rather than wait behind h2 forever.
  assert_eq(acts, [Resume(job=jid("p1"))])
  jobs.finish(jid("p1"), at(40L))
  assert_eq(jobs.step(m, free(10.0, 1000), not_suspended, at(50L)), [
    Start(job=jid("h2"), jobs_flag=Some(2)),
  ])
}

///|
test "a memory shortfall pauses nothing" {
  let jobs = @resource.Jobs::new(machine)
  jobs.submit(req("l", 9, Parallel(width=4), 0L, mem_mb=10000))
  let _ = jobs.step(machine, free(14.0, 28000), not_suspended, at(0L))
  jobs.submit(req("h", 1, Parallel(width=4), 1L, mem_mb=20000))
  // 8 cores free, but memory 10000 free minus reserve is 6000 < 20000.
  assert_eq(jobs.step(machine, free(8.0, 10000), not_suspended, at(1L)), [])
  assert_eq(jobs.state(jid("l")), Some(Running(started=at(0L), elapsed=sp(0L))))
}

///|
test "overrun gives exactly one CallBack when not suspended and End when suspended" {
  let jobs = @resource.Jobs::new(machine)
  jobs.submit(req("a", 1, Immediate, 0L, estimate=1000L))
  jobs.submit(req("b", 1, Immediate, 0L, estimate=1000L))
  let _ = jobs.step(machine, free(8.0, 8000), not_suspended, at(0L))
  assert_eq(jobs.step(machine, free(8.0, 8000), not_suspended, at(1000L)), [])
  let b_suspended = fn(s : @vocab.SessionId) { s == sid("s-b") }
  let acts = jobs.step(machine, free(8.0, 8000), b_suspended, at(1500L))
  assert_eq(acts, [
    CallBack(job=jid("a"), ran=sp(1500L), expected=sp(1000L)),
    End(job=jid("b"), ran=sp(1500L), expected=sp(1000L)),
  ])
  // No second callback; the ended job is forgotten; the called-back one runs on.
  assert_eq(jobs.step(machine, free(8.0, 8000), b_suspended, at(9000L)), [])
  assert_eq(jobs.state(jid("b")), None)
  assert_true(jobs.state(jid("a")) is Some(Running(..)))
}

///|
let vocabulary : @resource.Vocabulary = {
  commands: [
    {
      program: "moon",
      subcommands: ["check", "test", "fmt"],
      writes: true,
      network: false,
      class: Some(Parallel(width=4)),
      width: Some(4),
      estimate: sp(60000L),
    },
    {
      program: "git",
      subcommands: ["status", "diff"],
      writes: false,
      network: false,
      class: None,
      width: None,
      estimate: sp(1000L),
    },
    {
      program: "cargo",
      subcommands: [],
      writes: true,
      network: true,
      class: None,
      width: None,
      estimate: sp(60000L),
    },
    {
      program: "bench",
      subcommands: [],
      writes: false,
      network: false,
      class: Some(Exclusive(approved_by=person)),
      width: None,
      estimate: sp(60000L),
    },
  ],
}

///|
let scope : @resource.Scope = {
  worktree: "/work/tree",
  network: false,
  read_only: false,
}

///|
let caller : @vocab.Actor = SessionTool(sid("s1"))

///|
test "authorize: non-session actor refused, empty argv refused" {
  for actor in [@vocab.Actor::Person(person), Scheduler, Harness] {
    assert_eq(
      @resource.authorize(actor, ["git", "status"], scope, vocabulary),
      Refused(NotASession(actor~)),
    )
  }
  assert_eq(@resource.authorize(caller, [], scope, vocabulary), Refused(Empty))
  let r : @resource.RunRefusal = Empty
  assert_true(
    @vocab.Explain::constraint(r).length() > 0 &&
    @vocab.Explain::next_step(r).contains("moon"),
  )
}

///|
test "authorize: unknown program asked with nearest named" {
  assert_eq(
    @resource.authorize(caller, ["carg0", "build"], scope, vocabulary),
    AskPerson(reason=OutsideVocabulary(program="carg0", nearest=Some("cargo"))),
  )
  // A known program with a subcommand outside the vocabulary names the
  // nearest allowed subcommand.
  assert_eq(
    @resource.authorize(caller, ["git", "stauts"], scope, vocabulary),
    AskPerson(
      reason=OutsideVocabulary(program="git stauts", nearest=Some("git status")),
    ),
  )
  // An empty vocabulary names no one.
  assert_eq(
    @resource.authorize(caller, ["ls"], scope, { commands: [], }),
    AskPerson(reason=OutsideVocabulary(program="ls", nearest=None)),
  )
  let q = @resource.AskReason::OutsideVocabulary(
    program="carg0",
    nearest=Some("cargo"),
  )
  assert_true(q.question().contains("cargo"))
}

///|
test "authorize: write outside worktree asked, network without scope asked" {
  assert_true(
    @resource.authorize(
      caller,
      ["moon", "fmt", "/etc/hosts"],
      scope,
      vocabulary,
    )
    is AskPerson(reason=WritesOutsideScope(path="/etc/hosts")),
  )
  assert_true(
    @resource.authorize(caller, ["moon", "fmt", "../other"], scope, vocabulary)
    is AskPerson(reason=WritesOutsideScope(path="../other")),
  )
  assert_true(
    @resource.authorize(
      caller,
      ["moon", "fmt", "/work/tree/../x"],
      scope,
      vocabulary,
    )
    is AskPerson(reason=WritesOutsideScope(..)),
  )
  assert_true(
    @resource.authorize(
      caller,
      ["moon", "fmt", "/work/treehouse"],
      scope,
      vocabulary,
    )
    is AskPerson(reason=WritesOutsideScope(..)),
  )
  assert_true(
    @resource.authorize(
      caller,
      ["moon", "fmt", "/work/tree/src"],
      scope,
      vocabulary,
    )
    is Allowed(..),
  )
  assert_true(
    @resource.authorize(caller, ["cargo", "build"], scope, vocabulary)
    is AskPerson(reason=NeedsNetwork),
  )
  assert_true(
    @resource.authorize(
      caller,
      ["cargo", "build"],
      { ..scope, network: true, },
      vocabulary,
    )
    is Allowed(..),
  )
  assert_true(
    @resource.authorize(
      caller,
      ["moon", "fmt"],
      { ..scope, read_only: true, },
      vocabulary,
    )
    is AskPerson(reason=ReadOnlyScope(program="moon")),
  )
  assert_true(
    @resource.authorize(caller, ["bench"], scope, vocabulary)
    is AskPerson(reason=Exclusive),
  )
}

///|
test "authorize: an allowed command allowed" {
  match @resource.authorize(caller, ["moon", "test"], scope, vocabulary) {
    Allowed(spec~) => assert_eq(spec.program, "moon")
    other => {
      ignore(other)
      fail("expected Allowed")
    }
  }
  // Read-only scopes still run commands that do not write.
  assert_true(
    @resource.authorize(
      caller,
      ["git", "diff"],
      { ..scope, read_only: true, },
      vocabulary,
    )
    is Allowed(..),
  )
}

///|
test "every error and refusal explains a constraint and a next step" {
  let errors : Array[@resource.ResourceError] = [
    TooWide(job=jid("j"), resource="cores", asked=20, available=16),
    DuplicateJob(job=jid("j")),
    UnknownJob(job=jid("j")),
    NotRunning(job=jid("j")),
  ]
  for e in errors {
    assert_true(@vocab.Explain::constraint(e).length() > 0)
    assert_true(@vocab.Explain::next_step(e).length() > 0)
  }
  let refusals : Array[@resource.RunRefusal] = [
    NotASession(actor=Harness),
    Empty,
  ]
  for r in refusals {
    assert_true(@vocab.Explain::constraint(r).length() > 0)
    assert_true(@vocab.Explain::next_step(r).length() > 0)
  }
  let asks : Array[@resource.AskReason] = [
    OutsideVocabulary(program="x", nearest=None),
    ReadOnlyScope(program="x"),
    WritesOutsideScope(path="/x"),
    NeedsNetwork,
    Exclusive,
  ]
  for a in asks {
    assert_true(@vocab.Explain::constraint(a).length() > 0)
    assert_true(@vocab.Explain::next_step(a).length() > 0)
    assert_true(a.question().length() > 0)
  }
}

///|
test "a ledger view carries only own use and free room" {
  let ledger = @resource.Ledger::new()
  ledger.record(sid("a"), ModelCall(steps=3))
  ledger.record(sid("a"), ModelCall(steps=2))
  ledger.record(sid("a"), Job(cores=4, mem_mb=1000, ran=sp(10L)))
  ledger.record(sid("a"), Disk(bytes=500L))
  ledger.record(sid("a"), Disk(bytes=300L))
  ledger.record(sid("b"), ModelCall(steps=99))
  let view = ledger.view(sid("a"), 2, free(6.5, 9000))
  assert_eq(view, {
    own: { steps: 5, core_ms: 40L, mem_mb_ms: 10000L, disk_bytes: 300L, },
    free_slots: 2,
    free_cores: 6.5,
    free_mem_mb: 9000,
  })
  // A session with no use sees zeros, and nothing of anyone else's.
  let empty = ledger.view(sid("c"), 0, free(0.0, 0))
  assert_eq(empty.own, { steps: 0, core_ms: 0L, mem_mb_ms: 0L, disk_bytes: 0L, })
}

///|
fn refused(
  f : () -> Unit raise @resource.ResourceError,
) -> @resource.ResourceError? {
  try {
    f()
    None
  } catch {
    e => Some(e)
  }
}

///|
test "authorize: a path glued to a flag is seen" {
  for
    arg in [
      "--target-directory=/etc", "of=/etc/x", "-o/etc/x", "-o=/etc/x", "--dir=../x",
      "-I../x",
    ] {
    assert_true(
      @resource.authorize(caller, ["moon", "fmt", arg], scope, vocabulary)
      is AskPerson(reason=WritesOutsideScope(..)),
    )
  }
  for
    arg in [
      "--jobs=4", "-j4", "of=out.txt", "--dir=/work/tree/src", "-o/work/tree/x",
    ] {
    assert_true(
      @resource.authorize(caller, ["moon", "fmt", arg], scope, vocabulary)
      is Allowed(..),
    )
  }
}

///|
test "submit checks against the machine minus the reserve" {
  let jobs = @resource.Jobs::new(machine)
  // 16 cores, reserve 2: 14 usable; 32000 MB, reserve 4000: 28000 usable.
  jobs.submit(req("ok", 1, Parallel(width=14), 0L))
  assert_true(
    refused(() => jobs.submit(req("w", 1, Parallel(width=15), 0L)))
    is Some(TooWide(asked=15, available=14, ..)),
  )
  assert_true(
    refused(() => jobs.submit(req("m", 1, Immediate, 0L, mem_mb=30000)))
    is Some(TooWide(asked=30000, available=28000, ..)),
  )
}

///|
test "step reports a queued job the grown reserve no longer fits, once" {
  let jobs = @resource.Jobs::new(machine)
  jobs.submit(req("w", 1, Parallel(width=14), 0L))
  jobs.submit(req("m", 2, Immediate, 1L, mem_mb=20000))
  jobs.submit(req("n", 3, Immediate, 2L))
  let bigger : @resource.Machine = {
    ..machine,
    reserve_cores: 6,
    reserve_mem_mb: 20000,
  }
  assert_eq(jobs.step(bigger, free(16.0, 30000), not_suspended, at(0L)), [
    Unfittable(job=jid("w"), asked=14, usable=10),
    Unfittable(job=jid("m"), asked=20000, usable=12000),
    Start(job=jid("n"), jobs_flag=None),
  ])
  assert_eq(jobs.state(jid("w")), None)
  assert_eq(jobs.step(bigger, free(16.0, 30000), not_suspended, at(1L)), [])
}

///|
test "a called-back job whose session is later suspended is ended" {
  let jobs = @resource.Jobs::new(machine)
  jobs.submit(req("a", 1, Immediate, 0L, estimate=1000L))
  let _ = jobs.step(machine, free(8.0, 8000), not_suspended, at(0L))
  assert_eq(jobs.step(machine, free(8.0, 8000), not_suspended, at(1500L)), [
    CallBack(job=jid("a"), ran=sp(1500L), expected=sp(1000L)),
  ])
  assert_eq(jobs.step(machine, free(8.0, 8000), not_suspended, at(1600L)), [])
  let suspended = fn(_ : @vocab.SessionId) { true }
  assert_eq(jobs.step(machine, free(8.0, 8000), suspended, at(2000L)), [
    End(job=jid("a"), ran=sp(2000L), expected=sp(1000L)),
  ])
  assert_eq(jobs.state(jid("a")), None)
}

///|
test "authorize: grouped short flags are read letter by letter" {
  let wide = { ..scope, network: true, }
  assert_true(
    @resource.authorize(
      caller,
      ["moon", "fmt", "-xo/etc/passwd"],
      scope,
      vocabulary,
    )
    is AskPerson(reason=WritesOutsideScope(..)),
  )
  assert_true(
    @resource.authorize(
      caller,
      ["cargo", "build", "-xo/etc/passwd"],
      wide,
      vocabulary,
    )
    is AskPerson(reason=WritesOutsideScope(..)),
  )
  // An ordinary group of flags is still fine.
  assert_true(
    @resource.authorize(caller, ["cargo", "build", "-vq"], wide, vocabulary)
    is Allowed(..),
  )
  assert_true(
    @resource.authorize(
      caller,
      ["cargo", "build", "-xo/work/tree/out"],
      wide,
      vocabulary,
    )
    is Allowed(..),
  )
}

///|
test "a restored limiter continues from the saved limit, epoch and streak" {
  let params : @resource.LimiterParams = {
    start: 1,
    ceiling: 4,
    increase_after: 2,
  }
  let l = @resource.Limiter::restore(params, limit=3, epoch=5, streak=1)
  assert_eq(l.limit, 3)
  assert_eq(l.in_flight, 0)
  // One more success completes the streak of two and grows the limit.
  let t = l.try_acquire().unwrap()
  l.release(t, Some(Ok))
  assert_eq(l.limit, 4)
  // A 429 from a call that started in an earlier epoch does not halve again.
  l.release({ epoch: 4, }, Some(TooMany))
  assert_eq(l.limit, 4)
  l.release({ epoch: 5, }, Some(TooMany))
  assert_eq((l.limit, l.epoch), (2, 6))
  // Out-of-range saved values are clamped.
  let wild = @resource.Limiter::restore(params, limit=99, epoch=0, streak=-3)
  assert_eq((wild.limit, wild.streak), (4, 0))
  let low = @resource.Limiter::restore(params, limit=0, epoch=0, streak=0)
  assert_eq(low.limit, 1)
}

///|
test "the slot ledger balances when every slot taken was given back or reclaimed" {
  let events : Array[@resource.SlotEvent] = [
    Admitted,
    Acquired,
    Acquired,
    Released,
    Admitted,
    Acquired,
    Reclaimed,
    Left,
    PlaceReclaimed,
    Released,
  ]
  let balance = @resource.SlotBalance::of(events)
  assert_eq(balance.slots_held(), 0)
  assert_eq(balance.places_held(), 0)
  assert_eq(balance.remainder(slots_in_use=0, places_in_use=0), (0, 0))
  // One slot still held: the ledger and the observation agree on it.
  let open = balance.add(Acquired)
  assert_eq(open.remainder(slots_in_use=1, places_in_use=0), (0, 0))
  // A slot the ledger lost track of shows up as a remainder.
  assert_eq(open.remainder(slots_in_use=0, places_in_use=0), (1, 0))
}
