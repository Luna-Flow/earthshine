///|
fn rand_zset(rng : Rng, universe : Int32) -> @data.ZSet[Int32] {
  let items = []
  for _ in 0..<rng.below(8) {
    items.push((rng.below(universe), rng.below(5) - 2))
  }
  @data.ZSet::from_weighted(items)
}

///|
test "empty, singleton, from_array and weights" {
  let e : @data.ZSet[Int32] = @data.ZSet::empty()
  assert_true(e.is_empty())
  assert_eq(e.size(), 0)
  let s = @data.ZSet::singleton(7)
  assert_eq(s.weight(7), 1)
  assert_eq(s.weight(8), 0)
  let a = @data.ZSet::from_array([1, 2, 2, 3, 3, 3])
  assert_eq(a.weight(3), 3)
  assert_eq(a.size(), 3)
  let c = @data.ZSet::from_weighted([(1, 2), (1, -2), (2, 1)])
  assert_eq(c.to_array(), [(2, 1)])
  assert_true(@data.ZSet::from_array([1, 2]) == @data.ZSet::from_array([2, 1]))
  assert_true(@data.ZSet::from_array([1]) != @data.ZSet::from_array([1, 1]))
}

///|
test "plus, minus, negate and scale" {
  let a = @data.ZSet::from_weighted([(1, 2), (2, 1)])
  let b = @data.ZSet::from_weighted([(2, -1), (3, 4)])
  assert_true(a.plus(b) == @data.ZSet::from_weighted([(1, 2), (3, 4)]))
  assert_true(a.minus(a).is_empty())
  assert_true(
    a.minus(b) == @data.ZSet::from_weighted([(1, 2), (2, 2), (3, -4)]),
  )
  assert_true(a.negate() == @data.ZSet::from_weighted([(1, -2), (2, -1)]))
  assert_true(a.scale(3) == @data.ZSet::from_weighted([(1, 6), (2, 3)]))
  assert_true(a.scale(0).is_empty())
}

///|
test "map, filter, flat_map" {
  let a = @data.ZSet::from_weighted([(1, 2), (2, 1), (3, -1)])
  assert_true(
    a.map(fn(x) { x % 2 }) == @data.ZSet::from_weighted([(1, 1), (0, 1)]),
  )
  // Colliding images add their weights; cancelling ones vanish.
  assert_true(a.map(fn(_) { 0 }) == @data.ZSet::from_weighted([(0, 2)]))
  assert_true(
    a.filter(fn(x) { x >= 2 }) == @data.ZSet::from_weighted([(2, 1), (3, -1)]),
  )
  let expanded = a.flat_map(fn(x) { [x, x * 10] })
  let want = @data.ZSet::from_weighted([
    (1, 2),
    (10, 2),
    (2, 1),
    (20, 1),
    (3, -1),
    (30, -1),
  ])
  assert_true(expanded == want)
  assert_true(a.flat_map(fn(_) { ([] : Array[Int32]) }).is_empty())
}

///|
test "join multiplies weights and matches keys" {
  let l = @data.ZSet::from_weighted([
    ((1, "a"), 2),
    ((2, "b"), 1),
    ((9, "z"), 1),
  ])
  let r = @data.ZSet::from_weighted([((1, 10), 3), ((2, 20), -1), ((2, 21), 1)])
  let j = @data.join(l, r, fn(p) { p.0 }, fn(q) { q.0 })
  assert_eq(j.size(), 3)
  assert_eq(j.weight(((1, "a"), (1, 10))), 6)
  assert_eq(j.weight(((2, "b"), (2, 20))), -1)
  assert_eq(j.weight(((2, "b"), (2, 21))), 1)
  let none = @data.join(l, @data.ZSet::empty(), fn(p) { p.0 }, fn(
    q : (Int32, Int32),
  ) {
    q.0
  })
  assert_true(none.is_empty())
}

///|
test "distinct keeps positive weights as one" {
  let a = @data.ZSet::from_weighted([(1, 3), (2, -1), (3, 1)])
  assert_true(a.distinct() == @data.ZSet::from_weighted([(1, 1), (3, 1)]))
}

///|
test "group_count and group_sum" {
  let a = @data.ZSet::from_weighted([(1, 2), (2, 1), (3, 1), (4, -1)])
  let counts = a.group_count(fn(x) { x % 2 })
  assert_eq(counts.get(1), Some(3))
  assert_eq(counts.get(0), None)
  let sums = a.group_sum(fn(x) { x % 2 }, fn(x) { x.to_int64() * 10L })
  assert_eq(sums.get(1), Some(2L * 10L + 30L))
  assert_eq(sums.get(0), Some(20L - 40L))
  // Cancelling groups are absent.
  let c = @data.ZSet::from_weighted([(1, 1), (2, -1)])
  assert_eq(c.group_count(fn(_) { "k" }).get("k"), None)
  assert_eq(c.group_sum(fn(_) { "k" }, fn(_) { 5L }).get("k"), None)
}

///|
test "property: z-set laws" {
  for seed in 1..<60 {
    let rng = Rng::new(seed.to_uint64())
    let x = rand_zset(rng, 6)
    let y = rand_zset(rng, 6)
    let z = rand_zset(rng, 6)
    let empty : @data.ZSet[Int32] = @data.ZSet::empty()
    assert_true(x.plus(y) == y.plus(x))
    assert_true(x.plus(y).plus(z) == x.plus(y.plus(z)))
    assert_true(x.plus(empty) == x)
    assert_true(x.plus(x.negate()) == empty)
    assert_true(x.minus(y).plus(y) == x)
    assert_true(x.negate().negate() == x)
    assert_true(x.scale(2) == x.plus(x))
    // join is bilinear: it distributes over plus on either side.
    let key = fn(n : Int32) { n % 3 }
    let jl = @data.join(x.plus(y), z, key, key)
    let jr = @data.join(x, z, key, key).plus(@data.join(y, z, key, key))
    assert_true(jl == jr)
    let jl2 = @data.join(z, x.plus(y), key, key)
    let jr2 = @data.join(z, x, key, key).plus(@data.join(z, y, key, key))
    assert_true(jl2 == jr2)
    // join with the empty set is empty; join commutes up to swapping pairs.
    assert_true(@data.join(x, empty, key, key).is_empty())
    let swapped = @data.join(x, y, key, key)
    let other = @data.join(y, x, key, key).map(fn(p) { (p.1, p.0) })
    assert_true(swapped == other)
    // distinct is idempotent; map by a function is linear.
    assert_true(x.distinct().distinct() == x.distinct())
    let f = fn(n : Int32) { n / 2 }
    assert_true(x.plus(y).map(f) == x.map(f).plus(y.map(f)))
    assert_true(
      x.plus(y).filter(fn(n) { n > 2 }) ==
      x.filter(fn(n) { n > 2 }).plus(y.filter(fn(n) { n > 2 })),
    )
  }
}
