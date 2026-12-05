///|
/// SQL text with numbered parameters `?1`, `?2`, ... and the values bound to
/// them, in order. Values map to SQLite as: `Str` and `Ref` to TEXT, `Int` and
/// `Time` to INTEGER, `Bool` to INTEGER 0 or 1.
#derive(Eq, Debug)
pub struct Sql {
  text : String
  params : Array[Value]
}

///|
fn sql_type(t : ValueType) -> String {
  match t {
    Str | Ref => "TEXT"
    Int | Bool | Time => "INTEGER"
  }
}

///|
/// The INTEGER SQLite stores for a `UInt64` hash: the same 64 bits read as a
/// signed `Int64`, because SQLite integers are signed and reject values above
/// 2^63-1. Hashes in the `log` table's `prev` and `hash` columns use it.
pub fn hash_to_sql(h : UInt64) -> Int64 {
  h.reinterpret_as_int64()
}

///|
/// The inverse of `hash_to_sql`.
pub fn hash_from_sql(i : Int64) -> UInt64 {
  i.reinterpret_as_uint64()
}

///|
/// The statements that create the tables: `log` (whose `prev` and `hash`
/// hold `hash_to_sql` of the `UInt64` hashes), then one `STRICT` table
/// `a_<name>(e, v, tx)` per attribute in declaration order. Attribute names
/// are identifiers by construction, because `Schema::declare_` checks them.
pub fn ddl(schema : Schema) -> Array[String] {
  let out = [
    "CREATE TABLE \"log\" (\"seq\" INTEGER PRIMARY KEY, \"tx\" TEXT NOT NULL, \"at\" INTEGER NOT NULL, \"prev\" INTEGER, \"hash\" INTEGER NOT NULL) STRICT",
  ]
  for spec in schema.specs() {
    out.push(
      "CREATE TABLE \"a_\{spec.name}\" (\"e\" TEXT NOT NULL, \"v\" \{sql_type(spec.value_type)} NOT NULL, \"tx\" TEXT NOT NULL) STRICT",
    )
  }
  out
}

///|
/// An identifier or alias in double quotes. Names are restricted to
/// `[a-z][a-z0-9_]*`, so nothing inside needs escaping.
fn quote(name : String) -> String {
  "\"" + name + "\""
}

///|
fn require_identifier(name : String) -> Unit raise DataError {
  if !is_identifier(name) {
    raise BadIdentifier(name~)
  }
}

///|
/// Relations a rule body refers to, in body order, without repeats.
fn body_relations(rule : Rule) -> Array[String] {
  let out = []
  for lit in rule.body {
    match lit {
      Rel(name~, ..) => if !out.contains(name) { out.push(name) }
      _ => ()
    }
  }
  out
}

///|
fn rules_of(program : Program, name : String) -> Array[Rule] {
  program.rules.filter(fn(r) { r.head == name })
}

///|
fn is_self_recursive(rule : Rule) -> Bool {
  rule.body.any(fn(l) { l is Rel(name~, ..) && name == rule.head })
}

///|
/// Order the relations reachable from `name` so that each comes after the
/// ones it uses. Mutual recursion is `Unsupported`.
fn order_relations(
  program : Program,
  name : String,
  done : Array[String],
  active : Array[String],
) -> Unit raise DataError {
  if done.contains(name) {
    return
  }
  active.push(name)
  for rule in rules_of(program, name) {
    for dep in body_relations(rule) {
      if dep == name {
        continue
      }
      if active.contains(dep) {
        raise Unsupported(what="mutual recursion between \{name} and \{dep}")
      }
      order_relations(program, dep, done, active)
    }
  }
  active.pop() |> ignore
  done.push(name)
}

///|
priv struct Builder {
  params : Array[Value]
}

///|
fn Builder::param(self : Builder, v : Value) -> String {
  self.params.push(v)
  "?" + self.params.length().to_string()
}

///|
/// One SELECT: the body becomes FROM and WHERE, and `columns` are the
/// expressions to return, each with its output name.
fn select_text(
  b : Builder,
  body : Array[Literal],
  columns : Array[(Term, String)],
  distinct~ : Bool,
) -> String {
  let bound : Map[String, String] = Map([])
  let from = []
  let conds = []
  let term_sql = fn(t : Term) -> String {
    match t {
      Const(c) => b.param(c)
      Var(x) =>
        match bound.get(x) {
          Some(e) => e
          None => "NULL"
        }
    }
  }
  let bind = fn(t : Term, col : String) -> Unit {
    match t {
      Const(c) => conds.push(col + " = " + b.param(c))
      Var(x) =>
        match bound.get(x) {
          Some(e) => conds.push(col + " = " + e)
          None => bound[x] = col
        }
    }
  }
  let mut n = 0
  for lit in body {
    match lit {
      Fact(attr~, e~, v~) => {
        let tbl = "t" + n.to_string()
        from.push(quote("a_" + attr) + " AS " + quote(tbl))
        bind(e, quote(tbl) + "." + quote("e"))
        bind(v, quote(tbl) + "." + quote("v"))
        n = n + 1
      }
      Rel(name~, args~) => {
        let tbl = "t" + n.to_string()
        from.push(quote("r_" + name) + " AS " + quote(tbl))
        for i, a in args {
          bind(a, quote(tbl) + "." + quote("c" + i.to_string()))
        }
        n = n + 1
      }
      NotEqual(_, _) => ()
    }
  }
  for lit in body {
    if lit is NotEqual(x, y) {
      conds.push(term_sql(x) + " <> " + term_sql(y))
    }
  }
  let cols = columns.map(fn(c) { term_sql(c.0) + " AS " + quote(c.1) })
  let mut text = (if distinct { "SELECT DISTINCT " } else { "SELECT " }) +
    cols.join(", ")
  if !from.is_empty() {
    text = text + " FROM " + from.join(", ")
  }
  if !conds.is_empty() {
    text = text + " WHERE " + conds.join(" AND ")
  }
  text
}

///|
fn head_columns(rule : Rule) -> Array[(Term, String)] {
  rule.args.mapi(fn(i, t) { (t, "c" + i.to_string()) })
}

///|
fn dedup(xs : Array[String]) -> Array[String] {
  let out = []
  for x in xs {
    if !out.contains(x) {
      out.push(x)
    }
  }
  out
}

///|
/// Compile a goal over a program to one SQL query over the attribute tables
/// from `ddl`. Derived relations become common table expressions; a relation
/// that uses itself becomes a `WITH RECURSIVE` member whose recursive rules
/// each use it once. Every value is a bound parameter; names that become
/// identifiers, variables included, must match `[a-z][a-z0-9_]*`
/// (`BadIdentifier`); every identifier and alias is emitted in double quotes,
/// so a variable may be named `from` or `order`. The program
/// and goal are checked first. Mutual recursion, a rule using its own head
/// twice, a recursive relation with no non-recursive rule and a relation
/// with no arguments are `Unsupported`. The result columns are the goal's
/// variables in order of first appearance, named after them, or the single
/// column `found` when the goal has none; set semantics: a relation with one rule is `SELECT DISTINCT`, several rules are joined by `UNION`, and the final `SELECT` is `DISTINCT`.
pub fn compile(
  schema : Schema,
  program : Program,
  goal : Literal,
) -> Sql raise DataError {
  let goal_vars = dedup(literal_vars(goal))
  for x in goal_vars {
    require_identifier(x)
  }
  let goal_rule : Rule = {
    head: "#goal",
    args: goal_vars.map(fn(x) { Var(x) }),
    body: [goal],
  }
  Program::check({ rules: program.rules + [goal_rule], }, schema)
  let order : Array[String] = []
  match goal {
    Rel(name~, ..) => order_relations(program, name, order, [])
    _ => ()
  }
  for name in order {
    require_identifier(name)
  }
  let b = { params: [], }
  let members = []
  for name in order {
    let rules = rules_of(program, name)
    if rules[0].args.is_empty() {
      raise Unsupported(what="relation \{name} has no arguments")
    }
    let base = rules.filter(fn(r) { !is_self_recursive(r) })
    let rec_ = rules.filter(fn(r) { is_self_recursive(r) })
    if !rec_.is_empty() && base.is_empty() {
      raise Unsupported(what="relation \{name} has no non-recursive rule")
    }
    for r in rec_ {
      let uses = r.body.filter(fn(l) { l is Rel(name=n, ..) && n == name })
      if uses.length() > 1 {
        raise Unsupported(what="a rule of \{name} uses \{name} more than once")
      }
    }
    let cols = rules[0].args
      .mapi(fn(i, _) { quote("c" + i.to_string()) })
      .join(", ")
    // A single rule gets DISTINCT, several get UNION: either way the member
    // is a set, as the evaluator's relations are.
    let single = rules.length() == 1
    let selects = (base + rec_).map(fn(r) {
      "  " + select_text(b, r.body, head_columns(r), distinct=single)
    })
    members.push(
      quote("r_" + name) +
      "(\{cols}) AS (\n" +
      selects.join("\n  UNION\n") +
      "\n)",
    )
  }
  let columns : Array[(Term, String)] = if goal_vars.is_empty() {
    [(Const(Int(1L)), "found")]
  } else {
    goal_vars.map(fn(x) { (Var(x), x) })
  }
  let final_select = select_text(b, [goal], columns, distinct=true)
  let text = if members.is_empty() {
    final_select
  } else {
    "WITH RECURSIVE\n" + members.join(",\n") + "\n" + final_select
  }
  { text, params: b.params, }
}
