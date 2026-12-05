///|
/// A finite map from elements to nonzero integer weights: the free abelian
/// group over `T`. A weight of zero is absent. The weight of one change to a
/// view is +1 (added) or -1 (removed).
pub struct ZSet[T] {
  priv weights : Map[T, Int32]
}

///|
/// The empty Z-set: the identity of `plus`.
pub fn[T : Hash + Eq] ZSet::empty() -> ZSet[T] {
  { weights: Map([]), }
}

///|
/// `x` with weight 1.
pub fn[T : Hash + Eq] ZSet::singleton(x : T) -> ZSet[T] {
  ZSet::from_weighted([(x, 1)])
}

///|
/// The Z-set with the given pairs, adding the weights of repeated elements.
pub fn[T : Hash + Eq] ZSet::from_weighted(items : Array[(T, Int32)]) -> ZSet[T] {
  let z : ZSet[T] = ZSet::empty()
  for item in items {
    z.add_weight(item.0, item.1)
  }
  z
}

///|
/// The Z-set counting each element of `xs` once per occurrence.
pub fn[T : Hash + Eq] ZSet::from_array(xs : Array[T]) -> ZSet[T] {
  let z : ZSet[T] = ZSet::empty()
  for x in xs {
    z.add_weight(x, 1)
  }
  z
}

///|
fn[T : Hash + Eq] ZSet::add_weight(self : ZSet[T], x : T, w : Int32) -> Unit {
  let n = match self.weights.get(x) {
    Some(old) => old + w
    None => w
  }
  if n == 0 {
    self.weights.remove(x)
  } else {
    self.weights[x] = n
  }
}

///|
/// The weight of `x`; zero when absent.
pub fn[T : Hash + Eq] ZSet::weight(self : ZSet[T], x : T) -> Int32 {
  match self.weights.get(x) {
    Some(w) => w
    None => 0
  }
}

///|
/// The number of elements with nonzero weight.
pub fn[T] ZSet::size(self : ZSet[T]) -> Int32 {
  self.weights.length()
}

///|
/// Whether no element has nonzero weight.
pub fn[T] ZSet::is_empty(self : ZSet[T]) -> Bool {
  self.weights.length() == 0
}

///|
/// The (element, weight) pairs in insertion order.
pub fn[T] ZSet::to_array(self : ZSet[T]) -> Array[(T, Int32)] {
  self.weights.to_array()
}

///|
pub impl[T : Hash + Eq] Eq for ZSet[T] with fn equal(a, b) {
  a.size() == b.size() && a.weights.iter().all(fn(p) { b.weight(p.0) == p.1 })
}

///|
/// Pointwise sum of weights: commutative and associative with `empty` as
/// identity.
pub fn[T : Hash + Eq] ZSet::plus(self : ZSet[T], other : ZSet[T]) -> ZSet[T] {
  let z : ZSet[T] = ZSet::empty()
  for x, w in self.weights {
    z.add_weight(x, w)
  }
  for x, w in other.weights {
    z.add_weight(x, w)
  }
  z
}

///|
/// Every weight negated: the inverse of `self` under `plus`.
pub fn[T : Hash + Eq] ZSet::negate(self : ZSet[T]) -> ZSet[T] {
  self.scale(-1)
}

///|
/// `self + negate(other)`.
pub fn[T : Hash + Eq] ZSet::minus(self : ZSet[T], other : ZSet[T]) -> ZSet[T] {
  self.plus(other.negate())
}

///|
/// Every weight multiplied by `k`. Scaling by zero gives the empty Z-set.
pub fn[T : Hash + Eq] ZSet::scale(self : ZSet[T], k : Int32) -> ZSet[T] {
  let z : ZSet[T] = ZSet::empty()
  for x, w in self.weights {
    z.add_weight(x, w * k)
  }
  z
}

///|
/// Apply `f` to each element; elements that collide have their weights added.
pub fn[T, U : Hash + Eq] ZSet::map(self : ZSet[T], f : (T) -> U) -> ZSet[U] {
  let z : ZSet[U] = ZSet::empty()
  for x, w in self.weights {
    z.add_weight(f(x), w)
  }
  z
}

///|
/// Keep the elements satisfying `p`, with their weights.
pub fn[T : Hash + Eq] ZSet::filter(self : ZSet[T], p : (T) -> Bool) -> ZSet[T] {
  let z : ZSet[T] = ZSet::empty()
  for x, w in self.weights {
    if p(x) {
      z.add_weight(x, w)
    }
  }
  z
}

///|
/// Replace each element by the elements `f` returns, each with the weight of
/// the original.
pub fn[T, U : Hash + Eq] ZSet::flat_map(
  self : ZSet[T],
  f : (T) -> Array[U],
) -> ZSet[U] {
  let z : ZSet[U] = ZSet::empty()
  for x, w in self.weights {
    for y in f(x) {
      z.add_weight(y, w)
    }
  }
  z
}

///|
/// Pair up elements whose keys are equal; the weight of a pair is the product
/// of the weights. It is bilinear, so it distributes over `plus`.
pub fn[K : Hash + Eq, A : Hash + Eq, B : Hash + Eq] join(
  left : ZSet[A],
  right : ZSet[B],
  key_left : (A) -> K,
  key_right : (B) -> K,
) -> ZSet[(A, B)] {
  let index : Map[K, Array[(B, Int32)]] = Map([])
  for b, wb in right.weights {
    let k = key_right(b)
    match index.get(k) {
      Some(items) => items.push((b, wb))
      None => index[k] = [(b, wb)]
    }
  }
  let z : ZSet[(A, B)] = ZSet::empty()
  for a, wa in left.weights {
    match index.get(key_left(a)) {
      Some(items) =>
        for item in items {
          z.add_weight((a, item.0), wa * item.1)
        }
      None => ()
    }
  }
  z
}

///|
/// Positive weight becomes 1; zero and negative weights are absent.
pub fn[T : Hash + Eq] ZSet::distinct(self : ZSet[T]) -> ZSet[T] {
  let z : ZSet[T] = ZSet::empty()
  for x, w in self.weights {
    if w > 0 {
      z.add_weight(x, 1)
    }
  }
  z
}

///|
/// The total weight per key; keys whose weights cancel are absent.
pub fn[T, K : Hash + Eq] ZSet::group_count(
  self : ZSet[T],
  key : (T) -> K,
) -> Map[K, Int32] {
  let out : Map[K, Int32] = Map([])
  for x, w in self.weights {
    let k = key(x)
    let n = match out.get(k) {
      Some(old) => old + w
      None => w
    }
    out[k] = n
  }
  let zero = out.iter().filter(fn(p) { p.1 == 0 }).map(fn(p) { p.0 }).collect()
  for k in zero {
    out.remove(k)
  }
  out
}

///|
/// The sum of `weight * value(x)` per key; keys whose sums are zero are absent.
pub fn[T, K : Hash + Eq] ZSet::group_sum(
  self : ZSet[T],
  key : (T) -> K,
  value : (T) -> Int64,
) -> Map[K, Int64] {
  let out : Map[K, Int64] = Map([])
  for x, w in self.weights {
    let k = key(x)
    let n = w.to_int64() * value(x)
    out[k] = match out.get(k) {
      Some(old) => old + n
      None => n
    }
  }
  let zero = out.iter().filter(fn(p) { p.1 == 0L }).map(fn(p) { p.0 }).collect()
  for k in zero {
    out.remove(k)
  }
  out
}
