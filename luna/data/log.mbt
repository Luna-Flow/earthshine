///|
/// A change to the log: assert or retract one fact.
#derive(Eq, Debug)
pub(all) enum Op {
  Assert(EntityId, String, Value)
  Retract(EntityId, String, Value)
}

///|
/// One committed transaction. `prev` is the hash of the previous transaction,
/// absent for the first; `hash` covers this transaction and `prev`.
#derive(Eq, Debug)
pub struct Tx {
  id : TxId
  at : Int64
  prev : UInt64?
  datoms : Array[Datom]
  hash : UInt64
}

///|
/// An append-only sequence of transactions. No method removes or edits one.
pub struct Log {
  priv schema : Schema
  priv txs : Array[Tx]
  priv index : Map[String, Int32]
  priv facts : Map[(EntityId, String), Array[Datom]]
}

///|
/// An empty log over `schema`. Attributes declared on the schema later are
/// visible to the log.
pub fn Log::new(schema : Schema) -> Log {
  { schema, txs: [], index: Map([]), facts: Map([]), }
}

///|
/// An assert op built through a typed attribute.
pub fn[T] Log::assert_(e : EntityId, attr : Attr[T], v : T) -> Op {
  Assert(e, attr.name, (attr.encode)(v))
}

///|
/// A retract op built through a typed attribute.
pub fn[T] Log::retract_(e : EntityId, attr : Attr[T], v : T) -> Op {
  Retract(e, attr.name, (attr.encode)(v))
}

///|
fn fnv_bytes(h : UInt64, bytes : Bytes) -> UInt64 {
  let mut h = h
  for i = 0; i < bytes.length(); i = i + 1 {
    h = (h ^ bytes[i].to_uint64()) * 0x100000001b3UL
  }
  h
}

///|
fn enc_str(s : String) -> String {
  s.length().to_string() + ":" + s
}

///|
fn enc_value(v : Value) -> String {
  match v {
    Str(s) => "s" + enc_str(s)
    Int(n) => "i" + n.to_string() + ";"
    Bool(b) => if b { "b1" } else { "b0" }
    Ref(e) => "r" + enc_str(e.value)
    Time(ms) => "t" + ms.to_string() + ";"
  }
}

///|
fn tx_encoding(
  id : TxId,
  at : Int64,
  prev : UInt64?,
  datoms : Array[Datom],
) -> String {
  let b = StringBuilder()
  b.write_string("tx" + enc_str(id.value) + at.to_string() + ";")
  match prev {
    Some(p) => b.write_string("p" + p.to_string() + ";")
    None => b.write_string("n;")
  }
  for d in datoms {
    b.write_string(
      "d" +
      enc_str(d.e.value) +
      enc_str(d.a) +
      enc_value(d.v) +
      enc_str(d.tx.value) +
      (if d.added { "+" } else { "-" }),
    )
  }
  b.to_string()
}

///|
/// The FNV-1a 64 hash of a transaction's canonical encoding, which includes
/// the previous hash.
fn tx_hash(
  id : TxId,
  at : Int64,
  prev : UInt64?,
  datoms : Array[Datom],
) -> UInt64 {
  let seed = 0xcbf29ce484222325UL
  fnv_bytes(seed, @utf8.encode(tx_encoding(id, at, prev, datoms)))
}

///|
/// Append a transaction. Every op is checked against the schema in order.
/// For a `One` attribute asserting a new value retracts the old one in the
/// same transaction; asserting a value that is already current adds nothing.
/// Retracting a fact that is not current is `NotCurrent`. A transaction time
/// before the previous one is `TimeWentBack`, a repeated id `DuplicateTx`.
/// Nothing is appended when any check fails.
pub fn Log::transact(
  self : Log,
  id : TxId,
  at : Int64,
  ops : Array[Op],
) -> Tx raise DataError {
  if self.index.contains(id.value) {
    raise DuplicateTx(tx=id)
  }
  let last = self.txs.last()
  match last {
    Some(t) if at < t.at => raise TimeWentBack(at~, previous=t.at)
    _ => ()
  }
  let work = copy_facts(self.facts)
  let datoms : Array[Datom] = []
  for op in ops {
    match op {
      Assert(e, a, v) => {
        let spec = match self.schema.spec(a) {
          Some(s) => s
          None => raise UnknownAttribute(attr=a)
        }
        if v.value_type() != spec.value_type {
          raise WrongType(attr=a, expected=spec.value_type, got=v.value_type())
        }
        let current = match work.get((e, a)) {
          Some(ds) => ds
          None => []
        }
        if current.any(fn(d) { d.v == v }) {
          continue
        }
        if spec.cardinality == One {
          for old in current.copy() {
            let r = { ..old, tx: id, added: false, }
            datoms.push(r)
            apply_datom(work, r)
          }
        }
        let d = { e, a, v, tx: id, added: true, }
        datoms.push(d)
        apply_datom(work, d)
      }
      Retract(e, a, v) => {
        if self.schema.spec(a) is None {
          raise UnknownAttribute(attr=a)
        }
        let held = match work.get((e, a)) {
          Some(ds) => ds.any(fn(d) { d.v == v })
          None => false
        }
        if !held {
          raise NotCurrent(entity=e, attr=a, value=v)
        }
        let d = { e, a, v, tx: id, added: false, }
        datoms.push(d)
        apply_datom(work, d)
      }
    }
  }
  let prev = last.map(fn(t) { t.hash })
  let tx = { id, at, prev, datoms, hash: tx_hash(id, at, prev, datoms), }
  self.index[id.value] = self.txs.length()
  self.txs.push(tx)
  self.facts.clear()
  for k, v in work {
    self.facts[k] = v
  }
  tx
}

///|
/// Recompute the hash chain. A transaction that does not hash to its recorded
/// hash, or whose `prev` is not its predecessor's hash, is `ChainBroken`.
/// This detects accidental or careless edits, not malicious ones.
pub fn Log::verify(self : Log) -> Unit raise DataError {
  let mut prev : UInt64? = None
  for i, tx in self.txs {
    if tx.prev != prev || tx.hash != tx_hash(tx.id, tx.at, tx.prev, tx.datoms) {
      raise ChainBroken(at=i, tx=tx.id)
    }
    prev = Some(tx.hash)
  }
}

///|
/// The transactions in order.
pub fn Log::txs(self : Log) -> ArrayView[Tx] {
  self.txs
}

///|
/// The database after every transaction, rebuilt by folding the log.
pub fn Log::db(self : Log) -> Db {
  self.txs.fold(init=Db::empty(), fn(db, tx) { db.apply(tx) })
}

///|
/// The database right after transaction `tx`, or `UnknownTx`.
pub fn Log::as_of(self : Log, tx : TxId) -> Db raise DataError {
  match self.index.get(tx.value) {
    None => raise UnknownTx(tx~)
    Some(n) => {
      let mut db = Db::empty()
      for i = 0; i <= n; i = i + 1 {
        db = db.apply(self.txs[i])
      }
      db
    }
  }
}
