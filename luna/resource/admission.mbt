///|
/// A session that holds a share of an endpoint, as contention sees it.
#derive(Eq, Debug)
pub(all) struct Claimant {
  id : @vocab.SessionId
  priority : @vocab.Priority
  admitted : @vocab.Instant
}

///|
/// Whether a new session may start on an endpoint.
#derive(Eq, Debug)
pub(all) enum Admission {
  Admit
  /// Not now; the constraint says why.
  Wait(constraint~ : String)
}

///|
/// Admits a new session only while `active + waking < limit * factor`.
/// Sleeping sessions that are waking are counted first, so living sessions
/// come before new ones. Nobody is put to sleep by a refusal.
pub fn admit(
  limit : Int32,
  factor : Double,
  active : Int32,
  waking : Int32,
) -> Admission {
  let ceiling = limit.to_double() * factor
  if (active + waking).to_double() < ceiling {
    Admit
  } else {
    Wait(
      constraint="\{active} active and \{waking} waking sessions already fill the endpoint's current limit of \{limit} (factor \{factor})",
    )
  }
}

///|
/// Who sleeps when `claimants` exceed `room`: the lowest priority first, and
/// among equals the most recently admitted, until the rest fit. Empty when
/// demand fits.
pub fn to_sleep(
  claimants : Array[Claimant],
  room : Int32,
) -> Array[@vocab.SessionId] {
  let keep = if room < 0 { 0 } else { room }
  let excess = claimants.length() - keep
  if excess <= 0 {
    return []
  }
  let order = sorted(claimants, fn(a, b) {
    if a.priority != b.priority {
      b.priority.before(a.priority)
    } else if a.admitted != b.admitted {
      a.admitted > b.admitted
    } else {
      a.id > b.id
    }
  })
  order[:excess].map(fn(c) { c.id })
}

///|
/// A sleeping session as waking sees it.
#derive(Eq, Debug)
pub(all) struct Sleeper {
  id : @vocab.SessionId
  priority : @vocab.Priority
  slept : @vocab.Instant
}

///|
/// Who wakes into `room` free places: the highest priority first, and among
/// equals in the order they fell asleep. At most `room` ids.
pub fn wake_order(
  sleepers : Array[Sleeper],
  room : Int32,
) -> Array[@vocab.SessionId] {
  let take = if room < 0 { 0 } else { room }
  let order = sorted(sleepers, fn(a, b) {
    if a.priority != b.priority {
      a.priority.before(b.priority)
    } else if a.slept != b.slept {
      a.slept < b.slept
    } else {
      a.id < b.id
    }
  })
  let n = if take < order.length() { take } else { order.length() }
  order[:n].map(fn(s) { s.id })
}

///|
/// A stable insertion sort: `before(a, b)` says `a` goes first. Inputs are a
/// handful of sessions or jobs, so the quadratic cost does not matter and the
/// stability and determinism do.
fn[T] sorted(items : Array[T], before : (T, T) -> Bool) -> Array[T] {
  let out : Array[T] = []
  for item in items {
    let mut at = out.length()
    while at > 0 && before(item, out[at - 1]) {
      at -= 1
    }
    out.insert(at, item)
  }
  out
}
