///|
/// A rule argument: a variable or a constant.
#derive(Eq, Debug)
pub(all) enum Term {
  Var(String)
  Const(Value)
}

///|
/// A body literal or a query goal.
#derive(Eq, Debug)
pub(all) enum Literal {
  /// A current datom `(e, attr, v)`; `e` binds a `Ref` value.
  Fact(attr~ : String, e~ : Term, v~ : Term)
  /// A tuple of a derived relation.
  Rel(name~ : String, args~ : Array[Term])
  /// The two terms are different values. Both must be bound elsewhere.
  NotEqual(Term, Term)
}

///|
/// `head(args) :- body.` The head relation is derived from the body.
#derive(Eq, Debug)
pub(all) struct Rule {
  head : String
  args : Array[Term]
  body : Array[Literal]
}

///|
/// A set of rules. A relation is derived by all rules with its head name;
/// there are no other relations.
#derive(Eq, Debug)
pub(all) struct Program {
  rules : Array[Rule]
}

///|
/// One answer: variable names to values.
pub type Binding = Map[String, Value]

///|
/// A program, a goal and a decoder from a binding to a typed answer.
pub(all) struct Query[R] {
  program : Program
  goal : Literal
  decode : (Map[String, Value]) -> R?
}

///|
fn term_vars(t : Term, out : Array[String]) -> Unit {
  match t {
    Var(x) => out.push(x)
    Const(_) => ()
  }
}

///|
fn literal_vars(l : Literal) -> Array[String] {
  let out = []
  match l {
    Fact(e~, v~, ..) => {
      term_vars(e, out)
      term_vars(v, out)
    }
    Rel(args~, ..) =>
      for a in args {
        term_vars(a, out)
      }
    NotEqual(a, b) => {
      term_vars(a, out)
      term_vars(b, out)
    }
  }
  out
}

///|
fn check_const(
  attr : String,
  t : Term,
  want : ValueType,
) -> Unit raise DataError {
  match t {
    Const(c) =>
      if c.value_type() != want {
        raise WrongType(attr~, expected=want, got=c.value_type())
      }
    Var(_) => ()
  }
}

///|
/// Check a program against a schema: every `Fact` names a declared attribute
/// with constants of its type (`UnknownAttribute`, `WrongType`), every `Rel`
/// names a derived relation with the right number of arguments
/// (`UnknownRelation`, `ArityMismatch`), and every head and `NotEqual`
/// variable is bound by a `Fact` or `Rel` of the same body (`Unsafe`), and no
/// variable or `NotEqual` joins differently typed positions (`TypeConflict`),
/// and a constant argument of a `Rel` has the type of that column of the
/// relation (`WrongType`, naming the relation).
pub fn Program::check(self : Program, schema : Schema) -> Unit raise DataError {
  let arity : Map[String, Int32] = Map([])
  for rule in self.rules {
    match arity.get(rule.head) {
      Some(n) =>
        if n != rule.args.length() {
          raise ArityMismatch(
            relation=rule.head,
            expected=n,
            got=rule.args.length(),
          )
        }
      None => arity[rule.head] = rule.args.length()
    }
  }
  for i, rule in self.rules {
    let bound : Array[String] = []
    for lit in rule.body {
      match lit {
        Fact(attr~, e~, v~) => {
          let spec = match schema.spec(attr) {
            Some(s) => s
            None => raise UnknownAttribute(attr~)
          }
          check_const(attr, e, Ref)
          check_const(attr, v, spec.value_type)
          term_vars(e, bound)
          term_vars(v, bound)
        }
        Rel(name~, args~) => {
          match arity.get(name) {
            None => raise UnknownRelation(relation=name)
            Some(n) =>
              if n != args.length() {
                raise ArityMismatch(
                  relation=name,
                  expected=n,
                  got=args.length(),
                )
              }
          }
          for a in args {
            term_vars(a, bound)
          }
        }
        NotEqual(_, _) => ()
      }
    }
    let needed = []
    for a in rule.args {
      term_vars(a, needed)
    }
    for lit in rule.body {
      if lit is NotEqual(_, _) {
        needed.append(literal_vars(lit))
      }
    }
    for x in needed {
      if !bound.contains(x) {
        raise Unsafe(rule=i, variable=x)
      }
    }
  }
  check_types(self, schema)
}

///|
fn term_type(t : Term, vars : Map[String, ValueType]) -> (String, ValueType)? {
  match t {
    Const(c) => Some(("", c.value_type()))
    Var(x) =>
      match vars.get(x) {
        Some(vt) => Some((x, vt))
        None => None
      }
  }
}

///|
fn assign_type(
  vars : Map[String, ValueType],
  t : Term,
  vt : ValueType,
) -> Unit raise DataError {
  if t is Var(x) {
    match vars.get(x) {
      Some(old) =>
        if old != vt {
          raise TypeConflict(variable=x, first=old, second=vt)
        }
      None => vars[x] = vt
    }
  }
}

///|
/// Variable types from the positions they stand in: entity position is `Ref`,
/// value position is the attribute's type, and a derived relation's argument
/// types come from its heads, repeated to a fixpoint. A variable in two
/// positions of different types, or a `NotEqual` between differently typed
/// terms, is a `TypeConflict`.
fn check_types(program : Program, schema : Schema) -> Unit raise DataError {
  let sig : Map[String, Array[ValueType?]] = Map([])
  for rule in program.rules {
    if !sig.contains(rule.head) {
      sig[rule.head] = Array::make(rule.args.length(), None)
    }
  }
  let rule_vars = fn(rule : Rule) -> Map[String, ValueType] raise DataError {
    let vars : Map[String, ValueType] = Map([])
    for lit in rule.body {
      match lit {
        Fact(attr~, e~, v~) => {
          assign_type(vars, e, Ref)
          match schema.spec(attr) {
            Some(spec) => assign_type(vars, v, spec.value_type)
            None => ()
          }
        }
        Rel(name~, args~) =>
          for i, a in args {
            match sig.get(name) {
              Some(types) =>
                match types[i] {
                  Some(vt) => assign_type(vars, a, vt)
                  None => ()
                }
              None => ()
            }
          }
        NotEqual(_, _) => ()
      }
    }
    vars
  }
  let mut changed = true
  while changed {
    changed = false
    for rule in program.rules {
      let vars = rule_vars(rule)
      let types = sig[rule.head]
      for i, a in rule.args {
        match term_type(a, vars) {
          Some((x, vt)) =>
            match types[i] {
              Some(old) =>
                if old != vt {
                  raise TypeConflict(variable=x, first=old, second=vt)
                }
              None => {
                types[i] = Some(vt)
                changed = true
              }
            }
          None => ()
        }
      }
    }
  }
  for rule in program.rules {
    let vars = rule_vars(rule)
    for lit in rule.body {
      if lit is Rel(name~, args~) {
        for i, a in args {
          if a is Const(c) &&
            sig[name][i] is Some(want) &&
            c.value_type() != want {
            raise WrongType(attr=name, expected=want, got=c.value_type())
          }
        }
      }
      if lit is NotEqual(a, b) {
        match (term_type(a, vars), term_type(b, vars)) {
          (Some((x, p)), Some((y, q))) =>
            if p != q {
              let name = if x != "" { x } else { y }
              raise TypeConflict(variable=name, first=p, second=q)
            }
          _ => ()
        }
      }
    }
  }
}

///|
fn unify(t : Term, v : Value, b : Map[String, Value]) -> Map[String, Value]? {
  match t {
    Const(c) => if c == v { Some(b) } else { None }
    Var(x) =>
      match b.get(x) {
        Some(w) => if w == v { Some(b) } else { None }
        None => {
          let b2 = b.copy()
          b2[x] = v
          Some(b2)
        }
      }
  }
}

///|
fn term_value(t : Term, b : Map[String, Value]) -> Value? {
  match t {
    Const(c) => Some(c)
    Var(x) => b.get(x)
  }
}

///|
fn unify_all(
  ts : Array[Term],
  vs : Array[Value],
  b : Map[String, Value],
) -> Map[String, Value]? {
  if ts.length() != vs.length() {
    return None
  }
  let mut cur = b
  for i, t in ts {
    match unify(t, vs[i], cur) {
      Some(next) => cur = next
      None => return None
    }
  }
  Some(cur)
}

///|
/// All bindings satisfying `body`. Facts come from `pairs`; the tuples of the
/// `Rel` literal at body position `i` come from `tuples(i, name)`. `NotEqual`
/// literals are applied last, when every variable they need is bound.
fn match_body(
  body : Array[Literal],
  pairs : (String) -> Array[(Value, Value)],
  tuples : (Int32, String) -> Array[Array[Value]],
) -> Array[Map[String, Value]] {
  let mut current : Array[Map[String, Value]] = [Map([])]
  for i, lit in body {
    let next = []
    match lit {
      Fact(attr~, e~, v~) =>
        for b in current {
          for p in pairs(attr) {
            match unify(e, p.0, b) {
              Some(b1) =>
                match unify(v, p.1, b1) {
                  Some(b2) => next.push(b2)
                  None => ()
                }
              None => ()
            }
          }
        }
      Rel(name~, args~) =>
        for b in current {
          for t in tuples(i, name) {
            match unify_all(args, t, b) {
              Some(b1) => next.push(b1)
              None => ()
            }
          }
        }
      NotEqual(_, _) => next.append(current)
    }
    current = next
  }
  for lit in body {
    if lit is NotEqual(x, y) {
      current = current.filter(fn(b) {
        match (term_value(x, b), term_value(y, b)) {
          (Some(p), Some(q)) => p != q
          _ => false
        }
      })
    }
  }
  current
}

///|
fn head_tuple(rule : Rule, b : Map[String, Value]) -> Array[Value]? {
  let out = []
  for a in rule.args {
    match term_value(a, b) {
      Some(v) => out.push(v)
      None => return None
    }
  }
  Some(out)
}

///|
fn compare_tuples(a : Array[Value], b : Array[Value]) -> Int32 {
  let n = if a.length() < b.length() { a.length() } else { b.length() }
  for i = 0; i < n; i = i + 1 {
    let c = Compare::compare(a[i], b[i])
    if c != 0 {
      return c
    }
  }
  Compare::compare(a.length(), b.length())
}

///|
fn all_pairs(db : Db) -> (String) -> Array[(Value, Value)] {
  let by_attr : Map[String, Array[(Value, Value)]] = Map([])
  for d in db.datoms() {
    let p = (Value::Ref(d.e), d.v)
    match by_attr.get(d.a) {
      Some(items) => items.push(p)
      None => by_attr[d.a] = [p]
    }
  }
  fn(attr) {
    match by_attr.get(attr) {
      Some(items) => items
      None => []
    }
  }
}

///|
fn finish(
  rules : Array[Rule],
  full : Map[String, Map[Array[Value], Unit]],
) -> Map[String, Array[Array[Value]]] {
  let out : Map[String, Array[Array[Value]]] = Map([])
  for rule in rules {
    let tuples = match full.get(rule.head) {
      Some(rel) => rel.keys().collect()
      None => []
    }
    tuples.sort_by(compare_tuples)
    out[rule.head] = tuples
  }
  out
}

///|
fn tuples_of(
  rels : Map[String, Map[Array[Value], Unit]],
  name : String,
) -> Array[Array[Value]] {
  match rels.get(name) {
    Some(rel) => rel.keys().collect()
    None => []
  }
}

///|
fn new_relations(rules : Array[Rule]) -> Map[String, Map[Array[Value], Unit]] {
  let rels : Map[String, Map[Array[Value], Unit]] = Map([])
  for rule in rules {
    if !rels.contains(rule.head) {
      rels[rule.head] = Map([])
    }
  }
  rels
}

///|
/// The reference evaluator by naive iteration: apply every rule to the full
/// relations until nothing new appears. Slower than `evaluate`; it exists to
/// check it. Tuples are sorted.
pub fn evaluate_naive(
  db : Db,
  program : Program,
) -> Map[String, Array[Array[Value]]] {
  let pairs = all_pairs(db)
  let full = new_relations(program.rules)
  let mut changed = true
  while changed {
    changed = false
    for rule in program.rules {
      let bindings = match_body(rule.body, pairs, fn(_, name) {
        tuples_of(full, name)
      })
      for b in bindings {
        match head_tuple(rule, b) {
          Some(t) => {
            let rel = full[rule.head]
            if !rel.contains(t) {
              rel[t] = ()
              changed = true
            }
          }
          None => ()
        }
      }
    }
  }
  finish(program.rules, full)
}

///|
/// The reference evaluator, semi-naive: after a first pass, a rule is
/// re-applied only with one `Rel` literal restricted to the tuples new in the
/// last round, until no round adds anything. Returns every derived relation
/// as sorted tuples. Run `Program::check` first; an unchecked program may
/// derive less than it says. Equal to `evaluate_naive`.
pub fn evaluate(db : Db, program : Program) -> Map[String, Array[Array[Value]]] {
  let pairs = all_pairs(db)
  let full = new_relations(program.rules)
  let mut delta : Map[String, Map[Array[Value], Unit]] = new_relations(
    program.rules,
  )
  // Round 0: every rule against the (empty) derived relations.
  for rule in program.rules {
    let bindings = match_body(rule.body, pairs, fn(_, name) {
      tuples_of(full, name)
    })
    for b in bindings {
      match head_tuple(rule, b) {
        Some(t) => delta[rule.head][t] = ()
        None => ()
      }
    }
  }
  while delta.values().any(fn(rel) { rel.length() > 0 }) {
    for name, rel in delta {
      for t, _ in rel {
        full[name][t] = ()
      }
    }
    let next = new_relations(program.rules)
    for rule in program.rules {
      for i, lit in rule.body {
        match lit {
          Rel(name~, ..) if delta.contains(name) && delta[name].length() > 0 => {
            let bindings = match_body(rule.body, pairs, fn(j, n) {
              if j == i {
                tuples_of(delta, n)
              } else {
                tuples_of(full, n)
              }
            })
            for b in bindings {
              match head_tuple(rule, b) {
                Some(t) =>
                  if !full[rule.head].contains(t) {
                    next[rule.head][t] = ()
                  }
                None => ()
              }
            }
          }
          _ => ()
        }
      }
    }
    delta = next
  }
  finish(program.rules, full)
}

///|
/// Evaluate `program` and return the bindings that satisfy `goal`: matching
/// current datoms for a `Fact`, derived tuples for a `Rel`. A `NotEqual`
/// goal has an answer, the empty binding, only when both terms are constants
/// and differ. Answers come in value order of the matched tuples.
pub fn query(
  db : Db,
  program : Program,
  goal : Literal,
) -> Array[Map[String, Value]] {
  let out = []
  match goal {
    Fact(attr~, e~, v~) =>
      for p in all_pairs(db)(attr) {
        match unify(e, p.0, Map([])) {
          Some(b1) =>
            match unify(v, p.1, b1) {
              Some(b2) => out.push(b2)
              None => ()
            }
          None => ()
        }
      }
    Rel(name~, args~) => {
      let derived = evaluate(db, program)
      match derived.get(name) {
        Some(tuples) =>
          for t in tuples {
            match unify_all(args, t, Map([])) {
              Some(b) => out.push(b)
              None => ()
            }
          }
        None => ()
      }
    }
    NotEqual(Const(x), Const(y)) => if x != y { out.push(Map([])) }
    NotEqual(_, _) => ()
  }
  out
}

///|
/// Run a typed query: `query`, then decode every binding. A binding the
/// decoder rejects is `DecodeFailed`.
pub fn[R] run(db : Db, q : Query[R]) -> Array[R] raise DataError {
  let out = []
  for b in query(db, q.program, q.goal) {
    match (q.decode)(b) {
      Some(r) => out.push(r)
      None => raise DecodeFailed(binding=b)
    }
  }
  out
}
