///|
fn pair(a : Int32, b : Int32) -> Array[@data.Value] {
  [Ref(eid(a)), Ref(eid(b))]
}

///|
test "transitive closure of a chain, exactly" {
  let log = graph_log([(1, 2), (2, 3), (3, 4)])
  let out = @data.evaluate(log.db(), path_program())
  assert_eq(
    out.get("path"),
    Some([
      pair(1, 2),
      pair(1, 3),
      pair(1, 4),
      pair(2, 3),
      pair(2, 4),
      pair(3, 4),
    ]),
  )
  assert_eq(@data.evaluate_naive(log.db(), path_program()), out)
}

///|
test "a cycle terminates" {
  let log = graph_log([(1, 2), (2, 1)])
  let out = @data.evaluate(log.db(), path_program())
  assert_eq(out.get("path").map(fn(t) { t.length() }), Some(4))
}

///|
test "no facts derive nothing but the relation exists" {
  let log = graph_log([])
  let out = @data.evaluate(log.db(), path_program())
  assert_eq(out.get("path"), Some([]))
}

///|
/// Reachability by Floyd-Warshall, independent of Datalog.
fn closure(n : Int32, edges : Array[(Int32, Int32)]) -> Array[(Int32, Int32)] {
  let reach = Array::make(n * n, false)
  for p in edges {
    reach[p.0 * n + p.1] = true
  }
  for k in 0..<n {
    for i in 0..<n {
      for j in 0..<n {
        if reach[i * n + k] && reach[k * n + j] {
          reach[i * n + j] = true
        }
      }
    }
  }
  let out = []
  for i in 0..<n {
    for j in 0..<n {
      if reach[i * n + j] {
        out.push((i, j))
      }
    }
  }
  out
}

///|
fn random_edges(rng : Rng, n : Int32) -> Array[(Int32, Int32)] {
  let edges = []
  for _ in 0..<rng.below(3 * n) {
    edges.push((rng.below(n), rng.below(n)))
  }
  edges
}

///|
test "property: semi-naive equals naive on random transitive closures" {
  for seed in 1..<41 {
    let rng = Rng::new(seed.to_uint64())
    let n = 2 + rng.below(8)
    let edges = random_edges(rng, n)
    let log = graph_log(edges)
    for program in [path_program(), path_program_nonlinear()] {
      let semi = @data.evaluate(log.db(), program)
      let naive = @data.evaluate_naive(log.db(), program)
      assert_eq(semi, naive)
      // Both also equal the closure computed another way.
      let want = closure(n, edges).map(fn(p) { pair(p.0, p.1) })
      want.sort_by(fn(a, b) {
        Compare::compare(a[0], b[0]).lexical_or(Compare::compare(a[1], b[1]))
      })
      assert_eq(semi.get("path"), Some(want))
    }
  }
}

///|
fn Int32::lexical_or(self : Int32, other : Int32) -> Int32 {
  if self != 0 {
    self
  } else {
    other
  }
}

///|
test "query with Rel, Fact and NotEqual goals" {
  let log = graph_log([(1, 2), (2, 3)])
  let db = log.db()
  let from_one = @data.query(
    db,
    path_program(),
    Rel(name="path", args=[Const(Ref(eid(1))), v("y")]),
  )
  assert_eq(from_one.length(), 2)
  assert_eq(from_one[0].get("y"), Some(Ref(eid(2))))
  assert_eq(from_one[1].get("y"), Some(Ref(eid(3))))
  let edges = @data.query(
    db,
    { rules: [], },
    Fact(attr="edge", e=v("a"), v=v("b")),
  )
  assert_eq(edges.length(), 2)
  assert_eq(edges[0].get("a"), Some(Ref(eid(1))))
  let by_const = @data.query(
    db,
    { rules: [], },
    Fact(attr="edge", e=Const(Ref(eid(2))), v=v("b")),
  )
  assert_eq(by_const.map(fn(b) { b.get("b") }), [Some(Ref(eid(3)))])
  let unknown = @data.query(
    db,
    { rules: [], },
    Rel(name="nothing", args=[v("a")]),
  )
  assert_eq(unknown.length(), 0)
  assert_eq(
    @data.query(db, { rules: [], }, NotEqual(Const(Int(1L)), Const(Int(2L)))).length(),
    1,
  )
  assert_eq(
    @data.query(db, { rules: [], }, NotEqual(Const(Int(1L)), Const(Int(1L)))).length(),
    0,
  )
  assert_eq(
    @data.query(db, { rules: [], }, NotEqual(v("a"), Const(Int(1L)))).length(),
    0,
  )
}

///|
test "NotEqual filters bindings and works before its variables are bound" {
  let log = graph_log([(1, 2), (1, 3), (1, 1)])
  let prog : @data.Program = {
    rules: [
      {
        head: "other",
        args: [v("x"), v("y")],
        body: [NotEqual(v("x"), v("y")), Fact(attr="edge", e=v("x"), v=v("y"))],
      },
    ],
  }
  let out = @data.evaluate(log.db(), prog)
  assert_eq(out.get("other"), Some([pair(1, 2), pair(1, 3)]))
}

///|
test "rules can use constants and several relations" {
  let log = graph_log([(1, 2), (2, 3)])
  let prog : @data.Program = {
    rules: [
      {
        head: "start",
        args: [v("x")],
        body: [
          Fact(attr="edge", e=v("x"), v=v("y")),
          NotEqual(v("x"), Const(Ref(eid(2)))),
        ],
      },
      {
        head: "marked",
        args: [v("x"), Const(Str("s"))],
        body: [Rel(name="start", args=[v("x")])],
      },
    ],
  }
  let out = @data.evaluate(log.db(), prog)
  assert_eq(out.get("start"), Some([[Ref(eid(1))]]))
  assert_eq(out.get("marked"), Some([[Ref(eid(1)), Str("s")]]))
}

///|
fn check_rules(
  rules : Array[@data.Rule],
) -> @data.DataError? raise @data.DataError {
  let schema = graph_schema()
  let prog : @data.Program = { rules, }
  refused(fn() raise @data.DataError { prog.check(schema) })
}

///|
fn edge_body() -> Array[@data.Literal] {
  [Fact(attr="edge", e=v("x"), v=v("y"))]
}

///|
test "check accepts good programs" {
  let schema = graph_schema()
  path_program().check(schema)
  path_program_nonlinear().check(schema)
}

///|
test "check refuses an unknown attribute" {
  assert_eq(
    check_rules([
      {
        head: "a",
        args: [v("x")],
        body: [Fact(attr="ghost", e=v("x"), v=v("y"))],
      },
    ]),
    Some(UnknownAttribute(attr="ghost")),
  )
}

///|
test "check refuses a constant of the wrong type" {
  assert_eq(
    check_rules([
      {
        head: "a",
        args: [v("x")],
        body: [Fact(attr="edge", e=v("x"), v=Const(Str("no")))],
      },
    ]),
    Some(WrongType(attr="edge", expected=Ref, got=Str)),
  )
  assert_eq(
    check_rules([
      {
        head: "a",
        args: [v("x")],
        body: [Fact(attr="edge", e=Const(Int(1L)), v=v("x"))],
      },
    ]),
    Some(WrongType(attr="edge", expected=Ref, got=Int)),
  )
}

///|
test "check refuses an unknown relation and a wrong arity" {
  assert_eq(
    check_rules([
      { head: "a", args: [v("x")], body: [Rel(name="b", args=[v("x")])], },
    ]),
    Some(UnknownRelation(relation="b")),
  )
  assert_eq(
    check_rules(
      path_program().rules +
      [{ head: "q", args: [v("x")], body: [Rel(name="path", args=[v("x")])], }],
    ),
    Some(ArityMismatch(relation="path", expected=2, got=1)),
  )
  assert_eq(
    check_rules(
      path_program().rules +
      [{ head: "path", args: [v("x")], body: edge_body(), }],
    ),
    Some(ArityMismatch(relation="path", expected=2, got=1)),
  )
}

///|
test "check refuses unsafe rules" {
  assert_eq(
    check_rules([{ head: "a", args: [v("x"), v("free")], body: edge_body(), }]),
    Some(Unsafe(rule=0, variable="free")),
  )
  assert_eq(
    check_rules([
      { head: "ok", args: [v("x")], body: edge_body(), },
      {
        head: "a",
        args: [v("x")],
        body: [
          Fact(attr="edge", e=v("x"), v=v("y")),
          NotEqual(v("x"), v("nowhere")),
        ],
      },
    ]),
    Some(Unsafe(rule=1, variable="nowhere")),
  )
}

///|
test "run decodes bindings into typed answers" {
  let log = graph_log([(1, 2), (2, 3)])
  let q : @data.Query[(@data.EntityId, @data.EntityId)] = {
    program: path_program(),
    goal: Rel(name="path", args=[v("from"), v("to")]),
    decode: fn(b) {
      match (b.get("from"), b.get("to")) {
        (Some(Ref(a)), Some(Ref(c))) => Some((a, c))
        _ => None
      }
    },
  }
  let rows = @data.run(log.db(), q)
  assert_eq(rows, [(eid(1), eid(2)), (eid(1), eid(3)), (eid(2), eid(3))])
}

///|
test "a binding that does not decode is DecodeFailed" {
  let log = graph_log([(1, 2)])
  let q : @data.Query[Int32] = {
    program: path_program(),
    goal: Rel(name="path", args=[v("from"), v("to")]),
    decode: fn(_) { None },
  }
  let err = refused(fn() raise @data.DataError { @data.run(log.db(), q) })
  match err {
    Some(DecodeFailed(binding~)) => {
      assert_eq(binding.get("from"), Some(Ref(eid(1))))
      assert_eq(binding.get("to"), Some(Ref(eid(2))))
    }
    _ => fail("expected DecodeFailed")
  }
}

///|
test "a variable joined across attribute types is a TypeConflict" {
  let schema = people_schema()
  let prog : @data.Program = {
    rules: [
      {
        head: "same",
        args: [v("e"), v("e2")],
        body: [
          Fact(attr="name", e=v("e"), v=v("x")),
          Fact(attr="friend", e=v("e2"), v=v("x")),
        ],
      },
    ],
  }
  assert_eq(
    refused(fn() raise @data.DataError { prog.check(schema) }),
    Some(TypeConflict(variable="x", first=Str, second=Ref)),
  )
  // An entity variable used as a value of a Str attribute.
  let prog2 : @data.Program = {
    rules: [
      {
        head: "r",
        args: [v("e")],
        body: [Fact(attr="name", e=v("e"), v=v("e"))],
      },
    ],
  }
  assert_eq(
    refused(fn() raise @data.DataError { prog2.check(schema) }),
    Some(TypeConflict(variable="e", first=Ref, second=Str)),
  )
}

///|
test "derived relation argument types are inferred to a fixpoint" {
  let schema = people_schema()
  // `a` gets Str from name, `b` copies it, `c` is used at a Ref position.
  let prog : @data.Program = {
    rules: [
      {
        head: "a",
        args: [v("x")],
        body: [Fact(attr="name", e=v("e"), v=v("x"))],
      },
      { head: "b", args: [v("y")], body: [Rel(name="a", args=[v("y")])], },
      {
        head: "c",
        args: [v("z")],
        body: [
          Rel(name="b", args=[v("z")]),
          Fact(attr="friend", e=v("q"), v=v("z")),
        ],
      },
    ],
  }
  assert_eq(
    refused(fn() raise @data.DataError { prog.check(schema) }),
    Some(TypeConflict(variable="z", first=Str, second=Ref)),
  )
  // Rule order does not matter.
  let rev : @data.Program = { rules: prog.rules.rev(), }
  assert_true(
    refused(fn() raise @data.DataError { rev.check(schema) })
    is Some(TypeConflict(..)),
  )
}

///|
test "NotEqual between differently typed terms is a TypeConflict" {
  let schema = people_schema()
  let prog : @data.Program = {
    rules: [
      {
        head: "r",
        args: [v("e")],
        body: [Fact(attr="name", e=v("e"), v=v("n")), NotEqual(v("e"), v("n"))],
      },
    ],
  }
  assert_eq(
    refused(fn() raise @data.DataError { prog.check(schema) }),
    Some(TypeConflict(variable="e", first=Ref, second=Str)),
  )
  let prog2 : @data.Program = {
    rules: [
      {
        head: "r",
        args: [v("e")],
        body: [
          Fact(attr="age", e=v("e"), v=v("n")),
          NotEqual(v("n"), Const(Str("x"))),
        ],
      },
    ],
  }
  assert_eq(
    refused(fn() raise @data.DataError { prog2.check(schema) }),
    Some(TypeConflict(variable="n", first=Int, second=Str)),
  )
}

///|
test "well typed joins still pass the check" {
  let schema = people_schema()
  let prog : @data.Program = {
    rules: [
      {
        head: "pal",
        args: [v("a"), v("n")],
        body: [
          Fact(attr="friend", e=v("a"), v=v("b")),
          Fact(attr="name", e=v("b"), v=v("n")),
          NotEqual(v("a"), v("b")),
        ],
      },
    ],
  }
  prog.check(schema)
}
