///|
fn tid(s : String) -> @vocab.TaskId {
  { value: s, }
}

///|
fn sid(s : String) -> @vocab.SessionId {
  { value: s, }
}

///|
fn pid(s : String) -> @vocab.PersonId {
  { value: s, }
}

///|
fn at(ms : Int64) -> @vocab.Instant {
  { ms, }
}

///|
fn work(g : @task.TaskGraph, id : String) -> Unit raise @task.TaskError {
  g.apply(Created(id=tid(id), node=Work(title=id), contract=None, at=at(0L)))
}

///|
fn lease(
  g : @task.TaskGraph,
  id : String,
  who : String,
  gen : Int32,
) -> Unit raise @task.TaskError {
  g.apply(Leased(task=tid(id), session=sid(who), gen~))
}

///|
fn refused(f : () -> Unit raise @task.TaskError) -> @task.TaskError? {
  try {
    f()
    None
  } catch {
    e => Some(e)
  }
}

///|
fn rep(outcome : @task.Outcome) -> @task.Report {
  {
    outcome,
    summary: "s",
    body: None,
    exact: [],
    estimated: [],
    done: [],
    unfinished: [],
    steps: 3,
  }
}

///|
fn problem(r : @task.Report) -> @task.ReportProblem? {
  try r.check() catch {
    BadReport(reason~) => Some(reason)
    _ => None
  } noraise {
    _ => None
  }
}

///|
test "report check rules" {
  assert_true(problem(rep(Completed)) is None)
  assert_true(
    problem({ ..rep(Completed), summary: "  ", }) is Some(EmptySummary),
  )
  assert_true(problem(rep(Partial)) is Some(PartialWithoutUnfinished))
  assert_true(problem({ ..rep(Partial), unfinished: ["x"], }) is None)
  assert_true(
    problem({ ..rep(Completed), unfinished: ["x", "y"], })
    is Some(CompletedWithUnfinished(count=2)),
  )
  assert_true(
    problem(rep(Declined(constraint="", alternatives=["a"])))
    is Some(DeclinedWithoutConstraint),
  )
  assert_true(
    problem(rep(Declined(constraint="no disk", alternatives=[]))) is None,
  )
  assert_true(
    problem({
      ..rep(Completed),
      estimated: [{ what: "cost", value: "3", basis: "", }],
    })
    is Some(EstimateWithoutBasis(what="cost")),
  )
  assert_true(
    problem({
      ..rep(Completed),
      estimated: [{ what: "cost", value: "3", basis: "last run", }],
    })
    is None,
  )
  assert_true(problem(rep(NeedsRescope(proposal="split"))) is None)
}

///|
test "report has no length limit" {
  let long = "x".repeat(1000000)
  assert_true(
    problem({ ..rep(Completed), summary: long, exact: [long, long], }) is None,
  )
}

///|
test "lease fencing for recorded and reported" {
  let g = @task.TaskGraph::new()
  work(g, "a")
  lease(g, "a", "s1", 1)
  g.apply(Recorded(task=tid("a"), gen=1, evidence="one", at=at(1L)))
  g.apply(Moved(task=tid("a"), to=sid("s2"), by=Person(pid("p")), reason=None))
  // the older generation is refused for both writes
  let r1 = refused(() => {
    g.apply(Recorded(task=tid("a"), gen=1, evidence="late", at=at(2L)))
  })
  assert_true(r1 is Some(StaleLease(held=2, given=1, ..)))
  let r2 = refused(() => {
    g.apply(Reported(task=tid("a"), gen=1, report=rep(Completed)))
  })
  assert_true(r2 is Some(StaleLease(held=2, given=1, ..)))
  // a lease that is not newer is refused too
  assert_true(refused(() => lease(g, "a", "s3", 2)) is Some(StaleLease(..)))
  // the newer lease writes and closes
  g.apply(Recorded(task=tid("a"), gen=2, evidence="two", at=at(3L)))
  g.apply(Reported(task=tid("a"), gen=2, report=rep(Completed)))
  assert_true(g.status(tid("a")) is Some(Closed(Completed)))
  assert_eq(g.evidence(tid("a")).map(e => e.text), ["one", "two"])
}

///|
test "writes need a lease and an open task" {
  let g = @task.TaskGraph::new()
  work(g, "a")
  let r = refused(() => {
    g.apply(Recorded(task=tid("a"), gen=1, evidence="x", at=at(0L)))
  })
  assert_true(r is Some(NotLeased(..)))
  lease(g, "a", "s1", 1)
  g.apply(Reported(task=tid("a"), gen=1, report=rep(Completed)))
  let r2 = refused(() => {
    g.apply(Recorded(task=tid("a"), gen=1, evidence="x", at=at(0L)))
  })
  assert_true(r2 is Some(AlreadyClosed(..)))
  let r3 = refused(() => {
    g.apply(Recorded(task=tid("zz"), gen=1, evidence="x", at=at(0L)))
  })
  assert_true(r3 is Some(UnknownTask(..)))
}

///|
test "a refused report leaves the lease in place" {
  let g = @task.TaskGraph::new()
  work(g, "a")
  lease(g, "a", "s1", 1)
  let r = refused(() => {
    g.apply(Reported(task=tid("a"), gen=1, report=rep(Partial)))
  })
  assert_true(r is Some(BadReport(reason=PartialWithoutUnfinished)))
  assert_true(g.status(tid("a")) is Some(Leased(..)))
}

///|
test "moved is accepted from the holder and a person, refused from the scheduler" {
  let g = @task.TaskGraph::new()
  work(g, "a")
  lease(g, "a", "s1", 1)
  let sched = refused(() => {
    g.apply(Moved(task=tid("a"), to=sid("s2"), by=Scheduler, reason=None))
  })
  assert_true(sched is Some(NotAllowed(by=Scheduler, ..)))
  let other = refused(() => {
    g.apply(
      Moved(task=tid("a"), to=sid("s2"), by=SessionTool(sid("s9")), reason=None),
    )
  })
  assert_true(other is Some(NotAllowed(..)))
  g.apply(
    Moved(
      task=tid("a"),
      to=sid("s2"),
      by=SessionTool(sid("s1")),
      reason=Some("handing over"),
    ),
  )
  assert_true(g.status(tid("a")) is Some(Leased(by={ value: "s2", }, gen=2)))
  g.apply(Moved(task=tid("a"), to=sid("s3"), by=Person(pid("p")), reason=None))
  assert_true(g.status(tid("a")) is Some(Leased(by={ value: "s3", }, gen=3)))
  // the earlier holder's writes are stale now
  let r = refused(() => {
    g.apply(Recorded(task=tid("a"), gen=2, evidence="x", at=at(0L)))
  })
  assert_true(r is Some(StaleLease(held=3, given=2, ..)))
}

///|
test "dependency cycles are refused" {
  let g = @task.TaskGraph::new()
  work(g, "a")
  work(g, "b")
  work(g, "c")
  g.apply(Depends(task=tid("a"), on=tid("b")))
  g.apply(Depends(task=tid("b"), on=tid("c")))
  let r = refused(() => g.apply(Depends(task=tid("c"), on=tid("a"))))
  match r {
    Some(Cycle(path~)) =>
      assert_eq(path, [tid("c"), tid("a"), tid("b"), tid("c")])
    _ => fail("expected a cycle")
  }
  assert_true(
    refused(() => g.apply(Depends(task=tid("a"), on=tid("a"))))
    is Some(Cycle(..)),
  )
  assert_eq(g.dependencies(tid("c")), [])
}

///|
test "ready follows dependencies and answered requests" {
  let g = @task.TaskGraph::new()
  work(g, "a")
  work(g, "b")
  g.apply(
    Created(
      id=tid("q"),
      node=Request(question="which?", options=["x", "y"]),
      contract=None,
      at=at(0L),
    ),
  )
  g.apply(Depends(task=tid("b"), on=tid("a")))
  g.apply(Depends(task=tid("b"), on=tid("q")))
  assert_eq(g.ready(), [tid("a")])
  lease(g, "a", "s1", 1)
  assert_eq(g.ready(), [])
  g.apply(Reported(task=tid("a"), gen=1, report=rep(Completed)))
  assert_eq(g.ready(), [])
  // only a request can be answered
  let bad = refused(() => {
    g.apply(Answered(task=tid("a"), answer=Decline, by=pid("p")))
  })
  assert_true(bad is Some(WrongKind(..)))
  g.apply(Answered(task=tid("q"), answer=Accept("x"), by=pid("p")))
  assert_eq(g.ready(), [tid("b")])
  let twice = refused(() => {
    g.apply(Answered(task=tid("q"), answer=Cancel, by=pid("p")))
  })
  assert_true(twice is Some(AlreadyClosed(..)))
}

///|
test "evidence is kept after a move or a withdrawal" {
  let g = @task.TaskGraph::new()
  work(g, "a")
  lease(g, "a", "s1", 1)
  g.apply(Recorded(task=tid("a"), gen=1, evidence="found", at=at(5L)))
  g.apply(Moved(task=tid("a"), to=sid("s2"), by=Person(pid("p")), reason=None))
  assert_eq(g.evidence(tid("a")).length(), 1)
  g.apply(Recorded(task=tid("a"), gen=2, evidence="more", at=at(6L)))
  g.apply(Withdrawn(task=tid("a"), by=Person(pid("p"))))
  assert_true(g.status(tid("a")) is Some(Withdrawn))
  assert_eq(g.evidence(tid("a")).map(e => e.text), ["found", "more"])
  let r = refused(() => g.apply(Withdrawn(task=tid("a"), by=Person(pid("p")))))
  assert_true(r is Some(AlreadyClosed(..)))
}

///|
test "withdrawing needs the holder or a person" {
  let g = @task.TaskGraph::new()
  work(g, "a")
  let r = refused(() => g.apply(Withdrawn(task=tid("a"), by=Scheduler)))
  assert_true(r is Some(NotAllowed(..)))
}

///|
test "decider routes to the counterpart" {
  assert_true(@task.decider(Session(sid("parent")), pid("p")) is Parent(_))
  assert_true(
    @task.decider(Person(pid("p")), pid("p")) is Person({ value: "p", }),
  )
}

///|
fn proposed(
  g : @task.TaskGraph,
  d : @task.Decider,
  changes : Array[@task.Change],
) -> Unit raise @task.TaskError {
  let counterpart : @vocab.Counterpart = match d {
    Parent(s) => Session(s)
    Person(p) => Person(p)
  }
  g.apply(Proposed(id={ value: "pr", }, by=sid("kid"), counterpart~, changes~))
}

///|
test "a parent decides and the proposal is adopted into the graph" {
  let g = @task.TaskGraph::new()
  work(g, "a")
  let d = @task.decider(Session(sid("mom")), pid("p"))
  proposed(g, d, [
    NewTask(id=tid("n"), title="new"),
    Depend(task=tid("a"), on=tid("n")),
  ])
  assert_true(
    g.proposal_decider({ value: "pr", }) is Some(Parent({ value: "mom", })),
  )
  // someone else cannot decide
  let r = refused(() => {
    g.apply(Decided(id={ value: "pr", }, decision=Adopted(by=Person(pid("p")))))
  })
  assert_true(r is Some(NotAllowed(..)))
  g.apply(Decided(id={ value: "pr", }, decision=Adopted(by=Parent(sid("mom")))))
  assert_eq(g.dependencies(tid("a")), [tid("n")])
  assert_eq(g.ready(), [tid("n")])
  assert_true(g.proposal_decision({ value: "pr", }) is Some(Adopted(..)))
  // double decision is refused
  let again = refused(() => {
    g.apply(
      Decided(
        id={ value: "pr", },
        decision=NotAdopted(by=Parent(sid("mom")), reason=None),
      ),
    )
  })
  assert_true(again is Some(AlreadyDecided(..)))
}

///|
test "a person is the decider for a session with a person counterpart" {
  let g = @task.TaskGraph::new()
  let d = @task.decider(Person(pid("kcn")), pid("kcn"))
  proposed(g, d, [NewTask(id=tid("n"), title="new")])
  g.apply(
    Decided(
      id={ value: "pr", },
      decision=NotAdopted(by=Person(pid("kcn")), reason=Some("later")),
    ),
  )
  assert_eq(g.ids(), [])
  assert_eq(g.proposer({ value: "pr", }), Some(sid("kid")))
}

///|
test "passed on, only the person decides" {
  let g = @task.TaskGraph::new()
  proposed(g, Parent(sid("mom")), [NewTask(id=tid("n"), title="new")])
  // only the parent can pass it on
  let r0 = refused(() => {
    g.apply(
      Decided(
        id={ value: "pr", },
        decision=Forwarded(by=sid("other"), to=pid("p"), view=None),
      ),
    )
  })
  assert_true(r0 is Some(NotAllowed(..)))
  g.apply(
    Decided(
      id={ value: "pr", },
      decision=Forwarded(by=sid("mom"), to=pid("p"), view=Some("looks fine")),
    ),
  )
  assert_true(
    g.proposal_decider({ value: "pr", }) is Some(Person({ value: "p", })),
  )
  let r1 = refused(() => {
    g.apply(
      Decided(id={ value: "pr", }, decision=Adopted(by=Parent(sid("mom")))),
    )
  })
  assert_true(r1 is Some(NotAllowed(..)))
  let r2 = refused(() => {
    g.apply(
      Decided(
        id={ value: "pr", },
        decision=Forwarded(by=sid("mom"), to=pid("q"), view=None),
      ),
    )
  })
  assert_true(r2 is Some(NotAllowed(..)))
  g.apply(Decided(id={ value: "pr", }, decision=Adopted(by=Person(pid("p")))))
  assert_true(g.status(tid("n")) is Some(Open))
  let r3 = refused(() => {
    g.apply(Decided(id={ value: "pr", }, decision=Adopted(by=Person(pid("p")))))
  })
  assert_true(r3 is Some(AlreadyDecided(..)))
  let r4 = refused(() => {
    g.apply(
      Decided(id={ value: "nope", }, decision=Adopted(by=Person(pid("p")))),
    )
  })
  assert_true(r4 is Some(UnknownProposal(..)))
}

///|
test "check_changes refuses unknown ids, cycles and splitting a closed task" {
  let g = @task.TaskGraph::new()
  work(g, "a")
  work(g, "b")
  g.apply(Depends(task=tid("a"), on=tid("b")))
  lease(g, "b", "s1", 1)
  g.apply(Reported(task=tid("b"), gen=1, report=rep(Completed)))
  assert_true(
    refused(() => @task.check_changes(g, [Depend(task=tid("a"), on=tid("zz"))]))
    is Some(UnknownTask(..)),
  )
  assert_true(
    refused(() => @task.check_changes(g, [NewTask(id=tid("a"), title="again")]))
    is Some(DuplicateTask(..)),
  )
  assert_true(
    refused(() => @task.check_changes(g, [Depend(task=tid("b"), on=tid("a"))]))
    is Some(AlreadyClosed(..)),
  )
  assert_true(
    refused(() => {
      @task.check_changes(g, [Split(task=tid("b"), into=[tid("a")])])
    })
    is Some(AlreadyClosed(..)),
  )
  // a cycle that only exists through changes in the same batch
  assert_true(
    refused(() => {
      @task.check_changes(g, [
        NewTask(id=tid("x"), title="x"),
        NewTask(id=tid("y"), title="y"),
        Depend(task=tid("x"), on=tid("y")),
        Depend(task=tid("y"), on=tid("x")),
      ])
    })
    is Some(Cycle(..)),
  )
  // a cycle with existing edges: a waits on b, so b cannot wait on a
  work(g, "c")
  g.apply(Depends(task=tid("c"), on=tid("a")))
  assert_true(
    refused(() => @task.check_changes(g, [Depend(task=tid("a"), on=tid("c"))]))
    is Some(Cycle(..)),
  )
  // a sound batch passes, and a split makes the task wait on its parts
  @task.check_changes(g, [
    NewTask(id=tid("p1"), title="p1"),
    NewTask(id=tid("p2"), title="p2"),
    Split(task=tid("c"), into=[tid("p1"), tid("p2")]),
  ])
  // checking changes did not alter the graph
  assert_eq(g.dependencies(tid("c")), [tid("a")])
  // a proposal with a bad change is refused when proposed
  let r = refused(() => {
    proposed(g, Parent(sid("m")), [Depend(task=tid("c"), on=tid("zz"))])
  })
  assert_true(r is Some(UnknownTask(..)))
}

///|
test "accounting balances on a mixed graph" {
  let g = @task.TaskGraph::new()
  for id in ["d", "p", "r", "x", "run", "zz", "w", "idle"] {
    work(g, id)
  }
  let gens = [
    ("d", "s1"),
    ("p", "s1"),
    ("r", "s2"),
    ("x", "s2"),
    ("run", "s3"),
    ("zz", "s4"),
    ("w", "s5"),
  ]
  for pair in gens {
    lease(g, pair.0, pair.1, 1)
  }
  g.apply(Reported(task=tid("d"), gen=1, report=rep(Completed)))
  g.apply(
    Reported(task=tid("p"), gen=1, report={ ..rep(Partial), unfinished: ["u"], }),
  )
  g.apply(
    Reported(task=tid("r"), gen=1, report=rep(NeedsRescope(proposal="s"))),
  )
  g.apply(
    Reported(
      task=tid("x"),
      gen=1,
      report=rep(Declined(constraint="c", alternatives=[])),
    ),
  )
  g.apply(Withdrawn(task=tid("w"), by=Person(pid("p"))))
  let acc = @task.account(g, s => s == sid("s4"))
  assert_eq(acc, {
    completed: 1,
    partial: 1,
    rescoped: 1,
    declined: 1,
    open_running: 1,
    open_suspended: 1,
    withdrawn: 1,
  })
  assert_eq(g.started(), 7)
  assert_true(acc.balances(g.started()))
  // "idle" was never started, so it is not counted
  assert_true(!acc.balances(8))
}

///|
test "accounting fails to balance when a started task is unaccounted" {
  let g = @task.TaskGraph::new()
  work(g, "a")
  work(g, "b")
  lease(g, "a", "s1", 1)
  lease(g, "b", "s1", 1)
  let acc = @task.account(g, _ => false)
  assert_true(acc.balances(2))
  // a third started task that no event of the graph accounts for
  assert_true(!acc.balances(3))
}

///|
test "explain texts are calm and never blame" {
  let errs : Array[@task.TaskError] = [
    UnknownTask(task=tid("a")),
    DuplicateTask(task=tid("a")),
    StaleLease(task=tid("a"), held=2, given=1),
    NotLeased(task=tid("a")),
    Cycle(path=[tid("a"), tid("b"), tid("a")]),
    AlreadyClosed(task=tid("a")),
    NotAllowed(by=Scheduler, who_can="a person"),
    BadReport(reason=EmptySummary),
    BadReport(reason=PartialWithoutUnfinished),
    BadReport(reason=CompletedWithUnfinished(count=1)),
    BadReport(reason=DeclinedWithoutConstraint),
    BadReport(reason=EstimateWithoutBasis(what="w")),
    UnknownProposal(id={ value: "p", }),
    AlreadyDecided(id={ value: "p", }),
    WrongKind(task=tid("a"), expected="a request"),
    DuplicateProposal(id={ value: "p", }),
    NotReady(task=tid("a")),
  ]
  for e in errs {
    for text in [@vocab.Explain::constraint(e), @vocab.Explain::next_step(e)] {
      assert_true(!text.is_empty())
      assert_true(!text.contains("must"))
      assert_true(!text.contains("length"))
      assert_true(!text.contains("\u{2014}"))
    }
  }
}

///|
test "replay folds events into the same graph" {
  let events : Array[@task.TaskEvent] = [
    Created(id=tid("a"), node=Work(title="a"), contract=None, at=at(0L)),
    Leased(task=tid("a"), session=sid("s"), gen=1),
    Recorded(task=tid("a"), gen=1, evidence="e", at=at(1L)),
  ]
  let g = @task.TaskGraph::replay(events)
  let h = @task.TaskGraph::replay(events)
  assert_eq(g.status(tid("a")), h.status(tid("a")))
  assert_eq(g.evidence(tid("a")).length(), 1)
}

///|
test "a lease cannot take a task from its holder" {
  let g = @task.TaskGraph::new()
  work(g, "a")
  lease(g, "a", "s1", 1)
  let r = refused(() => lease(g, "a", "s2", 2))
  assert_true(r is Some(NotAllowed(..)))
  assert_true(g.status(tid("a")) is Some(Leased(by={ value: "s1", }, gen=1)))
}

///|
test "a lease needs every dependency resolved" {
  let g = @task.TaskGraph::new()
  work(g, "a")
  work(g, "b")
  g.apply(Depends(task=tid("a"), on=tid("b")))
  let r = refused(() => lease(g, "a", "s1", 1))
  assert_true(r is Some(NotReady(..)))
  assert_true(g.status(tid("a")) is Some(Open))
  lease(g, "b", "s1", 1)
  g.apply(Reported(task=tid("b"), gen=1, report=rep(Completed)))
  lease(g, "a", "s2", 1)
  assert_true(g.status(tid("a")) is Some(Leased(by={ value: "s2", }, gen=1)))
}

///|
test "a session is never its own counterpart" {
  let g = @task.TaskGraph::new()
  let r = refused(() => {
    g.apply(
      Proposed(
        id={ value: "pr", },
        by=sid("kid"),
        counterpart=Session(sid("kid")),
        changes=[NewTask(id=tid("n"), title="new")],
      ),
    )
  })
  assert_true(r is Some(NotAllowed(..)))
  assert_eq(g.proposer({ value: "pr", }), None)
}

///|
test "the graph computes the decider from the counterpart" {
  let g = @task.TaskGraph::new()
  g.apply(
    Proposed(
      id={ value: "pr", },
      by=sid("kid"),
      counterpart=Session(sid("mom")),
      changes=[],
    ),
  )
  assert_true(
    g.proposal_decider({ value: "pr", }) is Some(Parent({ value: "mom", })),
  )
}

///|
test "stored history cannot be edited through arrays" {
  let g = @task.TaskGraph::new()
  work(g, "a")
  lease(g, "a", "s1", 1)
  let r = rep(Completed)
  let done = ["x"]
  g.apply(Reported(task=tid("a"), gen=1, report={ ..r, done, }))
  done.push("y")
  assert_eq(g.report(tid("a")).unwrap().done, ["x"])
  g.report(tid("a")).unwrap().done.push("z")
  assert_eq(g.report(tid("a")).unwrap().done, ["x"])
  // declined alternatives, through the report and through the status
  work(g, "b")
  lease(g, "b", "s1", 1)
  let alts = ["p"]
  g.apply(
    Reported(
      task=tid("b"),
      gen=1,
      report=rep(Declined(constraint="c", alternatives=alts)),
    ),
  )
  alts.push("q")
  if g.status(tid("b")) is Some(Closed(Declined(alternatives~, ..))) {
    alternatives.push("w")
  }
  assert_true(
    g.status(tid("b")) is Some(Closed(Declined(alternatives=["p"], ..))),
  )
  // a proposal's split list
  let into = [tid("a")]
  work(g, "c")
  g.apply(
    Proposed(id={ value: "pr", }, by=sid("kid"), counterpart=Person(pid("p")), changes=[
      Split(task=tid("c"), into~),
    ]),
  )
  into.push(tid("zzz"))
  g.apply(Decided(id={ value: "pr", }, decision=Adopted(by=Person(pid("p")))))
  assert_eq(g.dependencies(tid("c")), [tid("a")])
}

///|
test "a task waiting on a withdrawn one is orphaned until someone decides" {
  let g = @task.TaskGraph::new()
  work(g, "a")
  work(g, "b")
  g.apply(Depends(task=tid("b"), on=tid("a")))
  assert_eq(g.orphaned(), [])
  g.apply(Withdrawn(task=tid("a"), by=Person(pid("p"))))
  // it neither goes ahead nor disappears by itself
  assert_true(!g.ready().contains(tid("b")))
  let s = g.orphaned()
  assert_eq(s, [{ task: tid("b"), waits_on: [tid("a")], }])
  let (q, options) = s[0].question()
  assert_true(q.contains("withdrawn"))
  assert_eq(options.length(), 3)
  // the framework cannot release it
  assert_true(
    refused(() => g.apply(Undepends(task=tid("b"), on=tid("a"), by=Scheduler)))
    is Some(NotAllowed(..)),
  )
  // a person releases it
  g.apply(Undepends(task=tid("b"), on=tid("a"), by=Person(pid("p"))))
  assert_eq(g.orphaned(), [])
  assert_true(g.ready().contains(tid("b")))
}

///|
test "a declined, rescoped or withdrawn dependency strands, not releases" {
  let g = @task.TaskGraph::new()
  for id in ["d", "r", "p", "ok", "w"] {
    work(g, id)
    work(g, "after-" + id)
    g.apply(Depends(task=tid("after-" + id), on=tid(id)))
  }
  for id in ["d", "r", "p", "ok"] {
    lease(g, id, "s1", 1)
  }
  g.apply(
    Reported(
      task=tid("d"),
      gen=1,
      report=rep(Declined(constraint="c", alternatives=[])),
    ),
  )
  g.apply(
    Reported(task=tid("r"), gen=1, report=rep(NeedsRescope(proposal="x"))),
  )
  g.apply(
    Reported(task=tid("p"), gen=1, report={
      ..rep(Partial),
      unfinished: ["rest"],
    }),
  )
  g.apply(Reported(task=tid("ok"), gen=1, report=rep(Completed)))
  g.apply(Withdrawn(task=tid("w"), by=Person(pid("p"))))
  let ready = g.ready()
  assert_true(!ready.contains(tid("after-d")))
  assert_true(!ready.contains(tid("after-r")))
  assert_true(!ready.contains(tid("after-w")))
  assert_true(ready.contains(tid("after-p")))
  assert_true(ready.contains(tid("after-ok")))
  let orphaned = g.orphaned().map(s => s.task)
  assert_eq(orphaned.length(), 3)
  for id in ["after-d", "after-r", "after-w"] {
    assert_true(orphaned.contains(tid(id)))
  }
  assert_true(refused(() => lease(g, "after-d", "s2", 1)) is Some(NotReady(..)))
}

///|
test "a person cannot move an open task that is not ready" {
  let g = @task.TaskGraph::new()
  work(g, "a")
  work(g, "b")
  g.apply(Depends(task=tid("b"), on=tid("a")))
  let r = refused(() => {
    g.apply(
      Moved(task=tid("b"), to=sid("s1"), by=Person(pid("p")), reason=None),
    )
  })
  assert_true(r is Some(NotLeased(..)))
  assert_true(g.status(tid("b")) is Some(Open))
  // the ordinary lease path still checks readiness
  assert_true(refused(() => lease(g, "b", "s1", 1)) is Some(NotReady(..)))
}

///|
test "only a person or the deciding session undepends" {
  let g = @task.TaskGraph::new()
  work(g, "a")
  g.apply(
    Created(
      id=tid("b"),
      node=Work(title="b"),
      contract=Some({
        task: tid("b"),
        asked_by: Session(sid("mom")),
        rule: { done_when: "x", may_stop_early: None, step_limit: 5, },
        agreed: at(0L),
      }),
      at=at(0L),
    ),
  )
  g.apply(Depends(task=tid("b"), on=tid("a")))
  let stranger = refused(() => {
    g.apply(Undepends(task=tid("b"), on=tid("a"), by=SessionTool(sid("rando"))))
  })
  assert_true(stranger is Some(NotAllowed(..)))
  assert_eq(g.dependencies(tid("b")), [tid("a")])
  assert_true(
    refused(() => g.apply(Undepends(task=tid("b"), on=tid("a"), by=Harness)))
    is Some(NotAllowed(..)),
  )
  g.apply(Undepends(task=tid("b"), on=tid("a"), by=SessionTool(sid("mom"))))
  assert_eq(g.dependencies(tid("b")), [])
}

///|
test "pending proposals go to the person when the deciding session is gone" {
  let g = @task.TaskGraph::new()
  let pr : @task.ProposalId = { value: "pr", }
  let other : @task.ProposalId = { value: "pr2", }
  g.apply(
    Proposed(id=pr, by=sid("kid"), counterpart=Session(sid("mom")), changes=[]),
  )
  g.apply(
    Proposed(id=other, by=sid("kid"), counterpart=Session(sid("aunt")), changes=[]),
  )
  g.apply(DeciderGone(session=sid("mom"), person=pid("p")))
  assert_true(g.proposal_decider(pr) is Some(Person({ value: "p", })))
  // another session's proposals are left as they were
  assert_true(g.proposal_decider(other) is Some(Parent({ value: "aunt", })))
  // the gone parent can no longer decide; the person can
  let late = refused(() => {
    g.apply(Decided(id=pr, decision=Adopted(by=Parent(sid("mom")))))
  })
  assert_true(late is Some(NotAllowed(..)))
  g.apply(Decided(id=pr, decision=Adopted(by=Person(pid("p")))))
  assert_true(g.proposal_decision(pr) is Some(Adopted(..)))
}

///|
test "a declined or cancelled request strands its dependents; accepted releases" {
  let g = @task.TaskGraph::new()
  for q in ["acc", "dec", "can"] {
    g.apply(
      Created(
        id=tid(q),
        node=Request(question="go on?", options=["yes"]),
        contract=None,
        at=at(0L),
      ),
    )
    work(g, "after-" + q)
    g.apply(Depends(task=tid("after-" + q), on=tid(q)))
  }
  g.apply(Answered(task=tid("acc"), answer=Accept("yes"), by=pid("p")))
  g.apply(Answered(task=tid("dec"), answer=Decline, by=pid("p")))
  g.apply(Answered(task=tid("can"), answer=Cancel, by=pid("p")))
  assert_eq(g.ready(), [tid("after-acc")])
  let orphaned = g.orphaned().map(s => s.task)
  assert_true(orphaned.contains(tid("after-dec")))
  assert_true(orphaned.contains(tid("after-can")))
  assert_true(!orphaned.contains(tid("after-acc")))
}
