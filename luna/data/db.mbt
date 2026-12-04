///|
/// One fact: entity, attribute, value, the transaction, and whether it was
/// asserted (`true`) or retracted (`false`).
#derive(Eq, Compare, Hash, Debug)
pub(all) struct Datom {
  e : EntityId
  a : String
  v : Value
  tx : TxId
  added : Bool
}

///|
/// An immutable database value: the current facts after some prefix of the
/// log. It is the fold that keeps current facts.
pub struct Db {
  priv facts : Map[(EntityId, String), Array[Datom]]
}

///|
fn copy_facts(
  facts : Map[(EntityId, String), Array[Datom]],
) -> Map[(EntityId, String), Array[Datom]] {
  let out = Map([])
  for k, ds in facts {
    out[k] = ds.copy()
  }
  out
}

///|
fn apply_datom(
  facts : Map[(EntityId, String), Array[Datom]],
  d : Datom,
) -> Unit {
  let key = (d.e, d.a)
  if d.added {
    match facts.get(key) {
      Some(ds) => if !ds.any(fn(x) { x.v == d.v }) { ds.push(d) }
      None => facts[key] = [d]
    }
  } else {
    match facts.get(key) {
      Some(ds) => {
        let kept = ds.filter(fn(x) { x.v != d.v })
        if kept.is_empty() {
          facts.remove(key)
        } else {
          facts[key] = kept
        }
      }
      None => ()
    }
  }
}

///|
/// The database with no facts.
pub fn Db::empty() -> Db {
  { facts: Map([]), }
}

///|
/// The database after one more transaction: the fold step.
pub fn Db::apply(self : Db, tx : Tx) -> Db {
  let facts = copy_facts(self.facts)
  for d in tx.datoms {
    apply_datom(facts, d)
  }
  { facts, }
}

///|
/// The value of a cardinality `One` attribute, or `None` when absent. For a
/// `Many` attribute this is the first value in datom order.
pub fn[T : Codec] Db::get(self : Db, e : EntityId, attr : Attr[T]) -> T? {
  match self.get_many(e, attr) {
    [first, ..] => Some(first)
    [] => None
  }
}

///|
/// All current values of an attribute on an entity, in value order.
pub fn[T : Codec] Db::get_many(
  self : Db,
  e : EntityId,
  attr : Attr[T],
) -> Array[T] {
  match self.facts.get((e, attr.name)) {
    None => []
    Some(ds) => {
      let vs = ds.map(fn(d) { d.v })
      vs.sort()
      vs.filter_map(fn(v) { T::from_value(v) })
    }
  }
}

///|
/// The entities whose attribute currently has `value`, in id order.
pub fn[T] Db::entities(self : Db, attr : Attr[T], value : T) -> Array[EntityId] {
  let want = (attr.encode)(value)
  let out = []
  for d in self.datoms() {
    if d.a == attr.name && d.v == want {
      out.push(d.e)
    }
  }
  out
}

///|
/// The current facts in a deterministic order: by entity, attribute, value.
pub fn Db::datoms(self : Db) -> Array[Datom] {
  let out = []
  for _, ds in self.facts {
    for d in ds {
      out.push(d)
    }
  }
  out.sort_by(fn(x, y) {
    let c = Compare::compare(x.e, y.e)
    if c != 0 {
      return c
    }
    let c = Compare::compare(x.a, y.a)
    if c != 0 {
      return c
    }
    Compare::compare(x.v, y.v)
  })
  out
}
