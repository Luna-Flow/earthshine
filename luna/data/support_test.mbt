///|
/// A deterministic linear congruential generator for property tests.
struct Rng {
  mut state : UInt64
}

///|
fn Rng::new(seed : UInt64) -> Rng {
  { state: seed, }
}

///|
/// A number in `0 ..< bound`.
fn Rng::below(self : Rng, bound : Int32) -> Int32 {
  self.state = self.state * 6364136223846793005UL + 1442695040888963407UL
  ((self.state >> 33) % bound.to_uint64()).to_int()
}

///|
fn eid(n : Int32) -> @data.EntityId {
  { value: @data.ulid(n.to_int64(), n.to_uint64()), }
}

///|
fn tid(n : Int32) -> @data.TxId {
  { value: @data.ulid(1000L + n.to_int64(), n.to_uint64()), }
}

///|
let name_attr : @data.Attr[String] = @data.Attr::new("name", One)

///|
let age_attr : @data.Attr[Int64] = @data.Attr::new("age", One)

///|
let tags_attr : @data.Attr[String] = @data.Attr::new("tags", Many)

///|
let active_attr : @data.Attr[Bool] = @data.Attr::new("active", One)

///|
let friend_attr : @data.Attr[@data.EntityId] = @data.Attr::new("friend", Many)

///|
let born_attr : @data.Attr[@data.Timestamp] = @data.Attr::new("born", One)

///|
fn people_schema() -> @data.Schema raise @data.DataError {
  let s = @data.Schema::new()
  s.declare_(name_attr)
  s.declare_(age_attr)
  s.declare_(tags_attr)
  s.declare_(active_attr)
  s.declare_(friend_attr)
  s.declare_(born_attr)
  s
}

///|
let edge_attr : @data.Attr[@data.EntityId] = @data.Attr::new("edge", Many)

///|
fn graph_schema() -> @data.Schema raise @data.DataError {
  let s = @data.Schema::new()
  s.declare_(edge_attr)
  s
}

///|
fn v(name : String) -> @data.Term {
  Var(name)
}

///|
/// `path(X, Y) :- edge(X, Y).  path(X, Y) :- path(X, Z), edge(Z, Y).`
fn path_program() -> @data.Program {
  {
    rules: [
      {
        head: "path",
        args: [v("x"), v("y")],
        body: [Fact(attr="edge", e=v("x"), v=v("y"))],
      },
      {
        head: "path",
        args: [v("x"), v("y")],
        body: [
          Rel(name="path", args=[v("x"), v("z")]),
          Fact(attr="edge", e=v("z"), v=v("y")),
        ],
      },
    ],
  }
}

///|
/// The same closure written with a nonlinear rule.
fn path_program_nonlinear() -> @data.Program {
  {
    rules: [
      {
        head: "path",
        args: [v("x"), v("y")],
        body: [Fact(attr="edge", e=v("x"), v=v("y"))],
      },
      {
        head: "path",
        args: [v("x"), v("y")],
        body: [
          Rel(name="path", args=[v("x"), v("z")]),
          Rel(name="path", args=[v("z"), v("y")]),
        ],
      },
    ],
  }
}

///|
/// A log holding the given edges between nodes numbered from zero.
fn graph_log(edges : Array[(Int32, Int32)]) -> @data.Log raise @data.DataError {
  let log = @data.Log::new(graph_schema())
  let ops = edges.map(fn(p) {
    @data.Log::assert_(eid(p.0), edge_attr, eid(p.1))
  })
  ignore(log.transact(tid(0), 1L, ops))
  log
}

///|
/// The error an action raises, if any.
fn[T] refused(f : () -> T raise @data.DataError) -> @data.DataError? {
  try {
    ignore(f())
    None
  } catch {
    e => Some(e)
  }
}
