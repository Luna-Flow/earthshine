///|
fn alice() -> @data.EntityId {
  eid(1)
}

///|
fn bob() -> @data.EntityId {
  eid(2)
}

///|
fn people_log() -> @data.Log raise @data.DataError {
  @data.Log::new(people_schema())
}

///|
test "transact asserts and the db reads back typed values" {
  let log = people_log()
  let tx = log.transact(tid(1), 10L, [
    @data.Log::assert_(alice(), name_attr, "Alice"),
    @data.Log::assert_(alice(), age_attr, 30L),
    @data.Log::assert_(alice(), active_attr, true),
    @data.Log::assert_(alice(), born_attr, { ms: 5L, }),
    @data.Log::assert_(alice(), friend_attr, bob()),
    @data.Log::assert_(alice(), tags_attr, "b"),
    @data.Log::assert_(alice(), tags_attr, "a"),
  ])
  assert_eq(tx.datoms.length(), 7)
  assert_eq(tx.prev, None)
  assert_eq(tx.at, 10L)
  let db = log.db()
  assert_eq(db.get(alice(), name_attr), Some("Alice"))
  assert_eq(db.get(alice(), age_attr), Some(30L))
  assert_eq(db.get(alice(), active_attr), Some(true))
  assert_eq(db.get(alice(), born_attr), Some({ ms: 5L, }))
  assert_eq(db.get(alice(), friend_attr), Some(bob()))
  assert_eq(db.get_many(alice(), tags_attr), ["a", "b"])
  assert_eq(db.get(bob(), name_attr), None)
  assert_eq(db.get_many(bob(), tags_attr), [])
  assert_eq(log.txs().length(), 1)
}

///|
test "a cardinality One assert retracts the old value in the same transaction" {
  let log = people_log()
  ignore(log.transact(tid(1), 1L, [@data.Log::assert_(alice(), age_attr, 30L)]))
  let tx = log.transact(tid(2), 2L, [@data.Log::assert_(alice(), age_attr, 31L)])
  assert_eq(tx.datoms.length(), 2)
  assert_eq(tx.datoms[0].added, false)
  assert_eq(tx.datoms[0].v, Int(30L))
  assert_eq(tx.datoms[1].added, true)
  assert_eq(tx.datoms[1].v, Int(31L))
  assert_eq(log.db().get(alice(), age_attr), Some(31L))
  assert_eq(log.db().datoms().length(), 1)
  assert_eq(tx.prev, Some(log.txs()[0].hash))
}

///|
test "asserting a current value adds nothing" {
  let log = people_log()
  ignore(
    log.transact(tid(1), 1L, [
      @data.Log::assert_(alice(), age_attr, 30L),
      @data.Log::assert_(alice(), tags_attr, "x"),
    ]),
  )
  let tx = log.transact(tid(2), 2L, [
    @data.Log::assert_(alice(), age_attr, 30L),
    @data.Log::assert_(alice(), tags_attr, "x"),
  ])
  assert_eq(tx.datoms.length(), 0)
}

///|
test "retract removes a current fact, within one transaction too" {
  let log = people_log()
  ignore(
    log.transact(tid(1), 1L, [
      @data.Log::assert_(alice(), tags_attr, "x"),
      @data.Log::assert_(alice(), tags_attr, "y"),
    ]),
  )
  ignore(
    log.transact(tid(2), 2L, [@data.Log::retract_(alice(), tags_attr, "x")]),
  )
  assert_eq(log.db().get_many(alice(), tags_attr), ["y"])
  ignore(
    log.transact(tid(3), 3L, [
      @data.Log::assert_(alice(), tags_attr, "z"),
      @data.Log::retract_(alice(), tags_attr, "z"),
    ]),
  )
  assert_eq(log.db().get_many(alice(), tags_attr), ["y"])
  assert_eq(log.db().get(alice(), tags_attr), Some("y"))
}

///|
test "refusals leave the log unchanged" {
  let log = people_log()
  ignore(log.transact(tid(1), 10L, [@data.Log::assert_(alice(), age_attr, 1L)]))
  let before = log.db().datoms()
  assert_eq(
    refused(fn() raise @data.DataError {
      log.transact(tid(2), 11L, [Assert(alice(), "ghost", Int(1L))])
    }),
    Some(UnknownAttribute(attr="ghost")),
  )
  assert_eq(
    refused(fn() raise @data.DataError {
      log.transact(tid(2), 11L, [Retract(alice(), "ghost", Int(1L))])
    }),
    Some(UnknownAttribute(attr="ghost")),
  )
  assert_eq(
    refused(fn() raise @data.DataError {
      log.transact(tid(2), 11L, [Assert(alice(), "age", Str("x"))])
    }),
    Some(WrongType(attr="age", expected=Int, got=Str)),
  )
  assert_eq(
    refused(fn() raise @data.DataError {
      log.transact(tid(2), 11L, [@data.Log::retract_(alice(), age_attr, 2L)])
    }),
    Some(NotCurrent(entity=alice(), attr="age", value=Int(2L))),
  )
  assert_eq(
    refused(fn() raise @data.DataError { log.transact(tid(2), 9L, []) }),
    Some(TimeWentBack(at=9L, previous=10L)),
  )
  assert_eq(
    refused(fn() raise @data.DataError { log.transact(tid(1), 11L, []) }),
    Some(DuplicateTx(tx=tid(1))),
  )
  // A failing op late in a transaction discards the earlier ones.
  assert_eq(
    refused(fn() raise @data.DataError {
      log.transact(tid(3), 12L, [
        @data.Log::assert_(bob(), age_attr, 5L),
        Assert(bob(), "ghost", Int(1L)),
      ])
    }),
    Some(UnknownAttribute(attr="ghost")),
  )
  assert_eq(log.txs().length(), 1)
  assert_eq(log.db().datoms(), before)
  assert_eq(log.db().get(bob(), age_attr), None)
  // The id of a refused transaction is still free.
  ignore(log.transact(tid(3), 12L, [@data.Log::assert_(bob(), age_attr, 5L)]))
  assert_eq(log.db().get(bob(), age_attr), Some(5L))
}

///|
test "equal transaction times are allowed" {
  let log = people_log()
  ignore(log.transact(tid(1), 10L, []))
  ignore(log.transact(tid(2), 10L, []))
  assert_eq(log.txs().length(), 2)
}

///|
test "entities finds who holds a value" {
  let log = people_log()
  ignore(
    log.transact(tid(1), 1L, [
      @data.Log::assert_(alice(), age_attr, 30L),
      @data.Log::assert_(bob(), age_attr, 30L),
      @data.Log::assert_(eid(3), age_attr, 31L),
      @data.Log::assert_(eid(3), tags_attr, "t"),
    ]),
  )
  assert_eq(log.db().entities(age_attr, 30L), [alice(), bob()])
  assert_eq(log.db().entities(age_attr, 99L), [])
  assert_eq(log.db().entities(tags_attr, "t"), [eid(3)])
}

///|
test "as_of answers any past transaction and refuses an unknown one" {
  let log = people_log()
  let t1 = log.transact(tid(1), 1L, [@data.Log::assert_(alice(), age_attr, 30L)])
  let t2 = log.transact(tid(2), 2L, [@data.Log::assert_(alice(), age_attr, 31L)])
  assert_eq(log.as_of(t1.id).get(alice(), age_attr), Some(30L))
  assert_eq(log.as_of(t2.id).get(alice(), age_attr), Some(31L))
  assert_eq(
    refused(fn() raise @data.DataError { log.as_of(tid(9)) }),
    Some(UnknownTx(tx=tid(9))),
  )
  assert_eq(@data.Db::empty().datoms(), [])
}

///|
test "datoms come in a deterministic order" {
  let a = people_log()
  let b = people_log()
  ignore(
    a.transact(tid(1), 1L, [
      @data.Log::assert_(bob(), age_attr, 2L),
      @data.Log::assert_(alice(), name_attr, "A"),
      @data.Log::assert_(alice(), age_attr, 1L),
    ]),
  )
  ignore(
    b.transact(tid(1), 1L, [
      @data.Log::assert_(alice(), age_attr, 1L),
      @data.Log::assert_(alice(), name_attr, "A"),
      @data.Log::assert_(bob(), age_attr, 2L),
    ]),
  )
  assert_eq(a.db().datoms(), b.db().datoms())
  assert_eq(a.db().datoms().map(fn(d) { (d.e, d.a) }), [
    (alice(), "age"),
    (alice(), "name"),
    (bob(), "age"),
  ])
}

///|
/// A random log over a few entities with every kind of op.
fn random_log(rng : Rng, n : Int32) -> @data.Log raise @data.DataError {
  let log = people_log()
  let mut at = 0L
  for i in 0..<n {
    at = at + rng.below(3).to_int64()
    let ops = []
    let retracted = []
    for _ in 0..<(1 + rng.below(4)) {
      let e = eid(rng.below(4))
      match rng.below(5) {
        0 => ops.push(@data.Log::assert_(e, age_attr, rng.below(5).to_int64()))
        1 => ops.push(@data.Log::assert_(e, tags_attr, "t\{rng.below(3)}"))
        2 => ops.push(@data.Log::assert_(e, name_attr, "n\{rng.below(3)}"))
        3 => {
          // Only a fact held before this transaction can be retracted.
          let held = log.db().get_many(e, tags_attr)
          if held.length() > 0 {
            let t = held[rng.below(held.length())]
            if !retracted.contains((e, t)) {
              retracted.push((e, t))
              ops.push(@data.Log::retract_(e, tags_attr, t))
            }
          }
        }
        _ => ops.push(@data.Log::assert_(e, friend_attr, eid(rng.below(4))))
      }
    }
    ignore(log.transact(tid(i), at, ops))
  }
  log
}

///|
/// Fold datoms by hand, independent of `Db`.
fn fold_facts(
  txs : ArrayView[@data.Tx],
) -> Array[(@data.EntityId, String, @data.Value)] {
  let facts = []
  for tx in txs {
    for d in tx.datoms {
      if d.added {
        facts.push((d.e, d.a, d.v))
      } else {
        let kept = facts.filter(fn(f) { f != (d.e, d.a, d.v) })
        facts.clear()
        facts.append(kept)
      }
    }
  }
  facts.sort()
  facts
}

///|
test "property: as_of after N transactions equals folding the first N" {
  for seed in 1..<16 {
    let rng = Rng::new(seed.to_uint64())
    let log = random_log(rng, 12)
    let txs = log.txs()
    for n in 1..<=txs.length() {
      let got = log.as_of(txs[n - 1].id).datoms().map(fn(d) { (d.e, d.a, d.v) })
      got.sort()
      assert_eq(got, fold_facts(txs[:n]))
    }
    let now = log.db().datoms().map(fn(d) { (d.e, d.a, d.v) })
    now.sort()
    assert_eq(now, fold_facts(txs))
  }
}

///|
test "verify accepts an honest log" {
  let rng = Rng::new(99UL)
  let log = random_log(rng, 10)
  log.verify()
  people_log().verify()
}

///|
test "property: verify detects a tampered transaction" {
  for seed in 1..<10 {
    let rng = Rng::new(seed.to_uint64())
    let log = random_log(rng, 8)
    log.verify()
    let candidates = []
    for i, tx in log.txs() {
      if tx.datoms.length() > 0 {
        candidates.push(i)
      }
    }
    let i = candidates[rng.below(candidates.length())]
    let tx = log.txs()[i]
    let old = tx.datoms[0]
    tx.datoms[0] = { ..old, v: Str("tampered"), }
    assert_eq(
      refused(fn() raise @data.DataError { log.verify() }),
      Some(ChainBroken(at=i, tx=tx.id)),
    )
    tx.datoms[0] = old
    log.verify()
  }
}

///|
test "the hash chain links each transaction to the previous one" {
  let log = people_log()
  let a = log.transact(tid(1), 1L, [@data.Log::assert_(alice(), age_attr, 1L)])
  let b = log.transact(tid(2), 2L, [@data.Log::assert_(alice(), age_attr, 2L)])
  assert_eq(b.prev, Some(a.hash))
  assert_true(a.hash != b.hash)
  // The same history in another log hashes the same.
  let other = people_log()
  let a2 = other.transact(tid(1), 1L, [
    @data.Log::assert_(alice(), age_attr, 1L),
  ])
  assert_eq(a2.hash, a.hash)
  // A different time hashes differently.
  let third = people_log()
  let a3 = third.transact(tid(1), 2L, [
    @data.Log::assert_(alice(), age_attr, 1L),
  ])
  assert_true(a3.hash != a.hash)
}
