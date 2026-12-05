///|
test "ddl creates the log and one strict table per attribute" {
  assert_eq(@data.ddl(graph_schema()), [
    "CREATE TABLE \"log\" (\"seq\" INTEGER PRIMARY KEY, \"tx\" TEXT NOT NULL, \"at\" INTEGER NOT NULL, \"prev\" INTEGER, \"hash\" INTEGER NOT NULL) STRICT",
    "CREATE TABLE \"a_edge\" (\"e\" TEXT NOT NULL, \"v\" TEXT NOT NULL, \"tx\" TEXT NOT NULL) STRICT",
  ])
  assert_eq(@data.ddl(people_schema()), [
    "CREATE TABLE \"log\" (\"seq\" INTEGER PRIMARY KEY, \"tx\" TEXT NOT NULL, \"at\" INTEGER NOT NULL, \"prev\" INTEGER, \"hash\" INTEGER NOT NULL) STRICT",
    "CREATE TABLE \"a_name\" (\"e\" TEXT NOT NULL, \"v\" TEXT NOT NULL, \"tx\" TEXT NOT NULL) STRICT",
    "CREATE TABLE \"a_age\" (\"e\" TEXT NOT NULL, \"v\" INTEGER NOT NULL, \"tx\" TEXT NOT NULL) STRICT",
    "CREATE TABLE \"a_tags\" (\"e\" TEXT NOT NULL, \"v\" TEXT NOT NULL, \"tx\" TEXT NOT NULL) STRICT",
    "CREATE TABLE \"a_active\" (\"e\" TEXT NOT NULL, \"v\" INTEGER NOT NULL, \"tx\" TEXT NOT NULL) STRICT",
    "CREATE TABLE \"a_friend\" (\"e\" TEXT NOT NULL, \"v\" TEXT NOT NULL, \"tx\" TEXT NOT NULL) STRICT",
    "CREATE TABLE \"a_born\" (\"e\" TEXT NOT NULL, \"v\" INTEGER NOT NULL, \"tx\" TEXT NOT NULL) STRICT",
  ])
  assert_eq(@data.ddl(@data.Schema::new()).length(), 1)
}

///|
test "a recursive query compiles to WITH RECURSIVE with bound parameters" {
  let q = @data.compile(
    graph_schema(),
    path_program(),
    Rel(name="path", args=[Const(Ref(eid(1))), v("y")]),
  )
  assert_eq(
    q.text,
    (
      #|WITH RECURSIVE
      #|"r_path"("c0", "c1") AS (
      #|  SELECT "t0"."e" AS "c0", "t0"."v" AS "c1" FROM "a_edge" AS "t0"
      #|  UNION
      #|  SELECT "t0"."c0" AS "c0", "t1"."v" AS "c1" FROM "r_path" AS "t0", "a_edge" AS "t1" WHERE "t1"."e" = "t0"."c1"
      #|)
      #|SELECT DISTINCT "t0"."c1" AS "y" FROM "r_path" AS "t0" WHERE "t0"."c0" = ?1
    ),
  )
  assert_eq(q.params, [Ref(eid(1))])
}

///|
test "a fact goal compiles to a plain select" {
  let q = @data.compile(
    graph_schema(),
    { rules: [], },
    Fact(attr="edge", e=v("a"), v=v("b")),
  )
  assert_eq(
    q.text,
    "SELECT DISTINCT \"t0\".\"e\" AS \"a\", \"t0\".\"v\" AS \"b\" FROM \"a_edge\" AS \"t0\"",
  )
  assert_eq(q.params, [])
  let q2 = @data.compile(
    people_schema(),
    { rules: [], },
    Fact(attr="active", e=v("p"), v=Const(Bool(true))),
  )
  assert_eq(
    q2.text,
    "SELECT DISTINCT \"t0\".\"e\" AS \"p\" FROM \"a_active\" AS \"t0\" WHERE \"t0\".\"v\" = ?1",
  )
  assert_eq(q2.params, [Bool(true)])
}

///|
test "repeated variables, constants and NotEqual become conditions" {
  let prog : @data.Program = {
    rules: [
      {
        head: "other",
        args: [v("x"), Const(Str("tag"))],
        body: [
          Fact(attr="edge", e=v("x"), v=v("y")),
          Fact(attr="edge", e=v("y"), v=v("x")),
          NotEqual(v("x"), v("y")),
          NotEqual(v("x"), Const(Ref(eid(5)))),
        ],
      },
    ],
  }
  let q = @data.compile(
    graph_schema(),
    prog,
    Rel(name="other", args=[v("n"), Const(Str("tag"))]),
  )
  assert_eq(
    q.text,
    (
      #|WITH RECURSIVE
      #|"r_other"("c0", "c1") AS (
      #|  SELECT DISTINCT "t0"."e" AS "c0", ?2 AS "c1" FROM "a_edge" AS "t0", "a_edge" AS "t1" WHERE "t1"."e" = "t0"."v" AND "t1"."v" = "t0"."e" AND "t0"."e" <> "t0"."v" AND "t0"."e" <> ?1
      #|)
      #|SELECT DISTINCT "t0"."c0" AS "n" FROM "r_other" AS "t0" WHERE "t0"."c1" = ?3
    ),
  )
  assert_eq(q.params, [Ref(eid(5)), Str("tag"), Str("tag")])
}

///|
test "a goal without variables returns the column found" {
  let q = @data.compile(
    graph_schema(),
    { rules: [], },
    Fact(attr="edge", e=Const(Ref(eid(1))), v=Const(Ref(eid(2)))),
  )
  assert_eq(
    q.text,
    "SELECT DISTINCT ?3 AS \"found\" FROM \"a_edge\" AS \"t0\" WHERE \"t0\".\"e\" = ?1 AND \"t0\".\"v\" = ?2",
  )
  assert_eq(q.params.length(), 3)
}

///|
test "compilation is deterministic and mentions only needed relations" {
  let prog : @data.Program = {
    rules: path_program().rules +
    [
      {
        head: "unused",
        args: [v("x")],
        body: [Fact(attr="edge", e=v("x"), v=v("y"))],
      },
    ],
  }
  let goal : @data.Literal = Rel(name="path", args=[v("a"), v("b")])
  let q1 = @data.compile(graph_schema(), prog, goal)
  let q2 = @data.compile(graph_schema(), path_program(), goal)
  assert_eq(q1, q2)
  assert_true(!q1.text.contains("r_unused"))
}

///|
test "a bad identifier is refused before it reaches SQL" {
  let schema = graph_schema()
  // A goal variable becomes a column name.
  assert_eq(
    refused(fn() raise @data.DataError {
      @data.compile(
        schema,
        path_program(),
        Rel(name="path", args=[v("X"), v("y")]),
      )
    }),
    Some(BadIdentifier(name="X")),
  )
  let injected = "y; DROP TABLE log"
  assert_eq(
    refused(fn() raise @data.DataError {
      @data.compile(
        schema,
        path_program(),
        Rel(name="path", args=[v("x"), v(injected)]),
      )
    }),
    Some(BadIdentifier(name=injected)),
  )
  // A relation name becomes a table name.
  let bad : @data.Program = {
    rules: [
      {
        head: "Bad-Name",
        args: [v("x")],
        body: [Fact(attr="edge", e=v("x"), v=v("y"))],
      },
    ],
  }
  assert_eq(
    refused(fn() raise @data.DataError {
      @data.compile(schema, bad, Rel(name="Bad-Name", args=[v("x")]))
    }),
    Some(BadIdentifier(name="Bad-Name")),
  )
}

///|
test "compile checks the program and the goal first" {
  let schema = graph_schema()
  assert_eq(
    refused(fn() raise @data.DataError {
      @data.compile(
        schema,
        path_program(),
        Fact(attr="ghost", e=v("a"), v=v("b")),
      )
    }),
    Some(UnknownAttribute(attr="ghost")),
  )
  assert_eq(
    refused(fn() raise @data.DataError {
      @data.compile(schema, path_program(), Rel(name="nope", args=[v("a")]))
    }),
    Some(UnknownRelation(relation="nope")),
  )
  assert_eq(
    refused(fn() raise @data.DataError {
      @data.compile(schema, path_program(), Rel(name="path", args=[v("a")]))
    }),
    Some(ArityMismatch(relation="path", expected=2, got=1)),
  )
  assert_eq(
    refused(fn() raise @data.DataError {
      @data.compile(schema, path_program(), NotEqual(v("a"), v("b")))
    }),
    Some(Unsafe(rule=2, variable="a")),
  )
  assert_eq(
    refused(fn() raise @data.DataError {
      @data.compile(
        schema,
        { rules: [], },
        Fact(attr="edge", e=v("a"), v=Const(Int(1L))),
      )
    }),
    Some(WrongType(attr="edge", expected=Ref, got=Int)),
  )
}

///|
test "what the SQL subset cannot express is Unsupported" {
  let schema = graph_schema()
  let mutual : @data.Program = {
    rules: [
      {
        head: "a",
        args: [v("x")],
        body: [Fact(attr="edge", e=v("x"), v=v("y"))],
      },
      { head: "a", args: [v("x")], body: [Rel(name="b", args=[v("x")])], },
      { head: "b", args: [v("x")], body: [Rel(name="a", args=[v("x")])], },
    ],
  }
  assert_eq(
    refused(fn() raise @data.DataError {
      @data.compile(schema, mutual, Rel(name="a", args=[v("x")]))
    }),
    Some(Unsupported(what="mutual recursion between b and a")),
  )
  assert_eq(
    refused(fn() raise @data.DataError {
      @data.compile(
        schema,
        path_program_nonlinear(),
        Rel(name="path", args=[v("x"), v("y")]),
      )
    }),
    Some(Unsupported(what="a rule of path uses path more than once")),
  )
  let no_base : @data.Program = {
    rules: [
      { head: "r", args: [v("x")], body: [Rel(name="r", args=[v("x")])], },
    ],
  }
  assert_eq(
    refused(fn() raise @data.DataError {
      @data.compile(schema, no_base, Rel(name="r", args=[v("x")]))
    }),
    Some(Unsupported(what="relation r has no non-recursive rule")),
  )
  let nullary : @data.Program = {
    rules: [
      { head: "any", args: [], body: [Fact(attr="edge", e=v("x"), v=v("y"))], },
    ],
  }
  assert_eq(
    refused(fn() raise @data.DataError {
      @data.compile(schema, nullary, Rel(name="any", args=[]))
    }),
    Some(Unsupported(what="relation any has no arguments")),
  )
}

///|
test "compile refuses a type confused join the evaluator would never match" {
  let prog : @data.Program = {
    rules: [
      {
        head: "same",
        args: [v("e")],
        body: [
          Fact(attr="name", e=v("e"), v=v("x")),
          Fact(attr="friend", e=v("e2"), v=v("x")),
        ],
      },
    ],
  }
  assert_eq(
    refused(fn() raise @data.DataError {
      @data.compile(people_schema(), prog, Rel(name="same", args=[v("e")]))
    }),
    Some(TypeConflict(variable="x", first=Str, second=Ref)),
  )
}

///|
test "variables named like SQL keywords are quoted" {
  let q = @data.compile(
    graph_schema(),
    { rules: [], },
    Fact(attr="edge", e=v("from"), v=v("order")),
  )
  assert_eq(
    q.text,
    "SELECT DISTINCT \"t0\".\"e\" AS \"from\", \"t0\".\"v\" AS \"order\" FROM \"a_edge\" AS \"t0\"",
  )
  let prog : @data.Program = {
    rules: [
      {
        head: "group",
        args: [v("select"), v("where")],
        body: [Fact(attr="edge", e=v("select"), v=v("where"))],
      },
    ],
  }
  let q2 = @data.compile(
    graph_schema(),
    prog,
    Rel(name="group", args=[v("from"), v("from")]),
  )
  assert_true(q2.text.contains("\"r_group\"(\"c0\", \"c1\") AS ("))
  assert_true(q2.text.contains("AS \"from\""))
}

///|
test "hashes round-trip through the signed INTEGER SQLite stores" {
  for
    h in [
      0UL, 1UL, 0x7FFFFFFFFFFFFFFFUL, 0x8000000000000000UL, 0xFFFFFFFFFFFFFFFFUL,
    ] {
    assert_eq(@data.hash_from_sql(@data.hash_to_sql(h)), h)
  }
  assert_eq(@data.hash_to_sql(0xFFFFFFFFFFFFFFFFUL), -1L)
  assert_eq(@data.hash_to_sql(0x8000000000000000UL), -9223372036854775808L)
}

///|
test "every relation member and the final select is a set" {
  let program : @data.Program = {
    rules: [
      {
        head: "src",
        args: [v("x")],
        body: [Fact(attr="edge", e=v("x"), v=v("y"))],
      },
      {
        head: "both",
        args: [v("x")],
        body: [Rel(name="src", args=[v("x")]), Rel(name="src", args=[v("x")])],
      },
    ],
  }
  let q = @data.compile(
    graph_schema(),
    program,
    Rel(name="both", args=[v("x")]),
  )
  // Single-rule members are SELECT DISTINCT; the final select is DISTINCT.
  assert_true(q.text.contains("\"r_src\"(\"c0\") AS (\n  SELECT DISTINCT "))
  assert_true(q.text.contains("\"r_both\"(\"c0\") AS (\n  SELECT DISTINCT "))
  assert_true(
    q.text.contains("\nSELECT DISTINCT \"t0\".\"c0\" AS \"x\" FROM \"r_both\""),
  )
  assert_true(!q.text.contains("UNION"))
  // Several rules are joined by UNION, each member still a set.
  let two : @data.Program = {
    rules: [
      {
        head: "src",
        args: [v("x")],
        body: [Fact(attr="edge", e=v("x"), v=v("y"))],
      },
      {
        head: "src",
        args: [v("y")],
        body: [Fact(attr="edge", e=v("x"), v=v("y"))],
      },
    ],
  }
  let q2 = @data.compile(graph_schema(), two, Rel(name="src", args=[v("x")]))
  assert_true(q2.text.contains("\n  UNION\n"))
  assert_true(
    q2.text.contains("\nSELECT DISTINCT \"t0\".\"c0\" AS \"x\" FROM \"r_src\""),
  )
}

///|
test "a constant argument of a Rel must have its column's type" {
  let schema = people_schema()
  let program : @data.Program = {
    rules: [
      {
        head: "act",
        args: [v("p")],
        body: [Fact(attr="active", e=v("p"), v=v("b"))],
      },
    ],
  }
  let _ = program
  let two : @data.Program = {
    rules: [
      {
        head: "act",
        args: [v("p"), v("b")],
        body: [Fact(attr="active", e=v("p"), v=v("b"))],
      },
      {
        head: "link",
        args: [v("p"), v("q")],
        body: [Fact(attr="friend", e=v("p"), v=v("q"))],
      },
    ],
  }
  assert_eq(
    refused(fn() raise @data.DataError {
      two.check(schema)
      let _ = @data.compile(
        schema,
        two,
        Rel(name="act", args=[v("p"), Const(Int(1L))]),
      )
    }),
    Some(WrongType(attr="act", expected=Bool, got=Int)),
  )
  assert_eq(
    refused(fn() raise @data.DataError {
      let _ = @data.compile(
        schema,
        two,
        Rel(name="link", args=[v("p"), Const(Str("x"))]),
      )
    }),
    Some(WrongType(attr="link", expected=Ref, got=Str)),
  )
  // The right types still compile.
  let _ = @data.compile(
    schema,
    two,
    Rel(name="act", args=[v("p"), Const(Bool(true))]),
  )
}
