///|
/// A session that holds a share of an endpoint, as admission sees it.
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
/// Admits a new session only while `active + resuming < limit * factor`.
/// Suspended sessions that are resuming are counted first, so existing sessions
/// come before new ones. Nobody is suspended by a refusal.
pub fn admit(
  limit : Int32,
  factor : Double,
  active : Int32,
  resuming : Int32,
) -> Admission {
  let ceiling = limit.to_double() * factor
  if (active + resuming).to_double() < ceiling {
    Admit
  } else {
    Wait(
      constraint="\{active} active and \{resuming} resuming sessions already fill the endpoint's current limit of \{limit} (factor \{factor})",
    )
  }
}

///|
/// Who is suspended when `claimants` exceed `room`: the lowest priority first, and
/// among equals the most recently admitted, until the rest fit. Empty when
/// demand fits.
pub fn to_suspend(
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
/// A suspended session as resuming sees it.
#derive(Eq, Debug)
pub(all) struct SuspendedSession {
  id : @vocab.SessionId
  priority : @vocab.Priority
  suspended_at : @vocab.Instant
}

///|
/// Who resumes into `room` free places: the highest priority first, and among
/// equals in the order they were suspended. At most `room` ids.
pub fn resume_order(
  suspended : Array[SuspendedSession],
  room : Int32,
) -> Array[@vocab.SessionId] {
  let take = if room < 0 { 0 } else { room }
  let order = sorted(suspended, fn(a, b) {
    if a.priority != b.priority {
      a.priority.before(b.priority)
    } else if a.suspended_at != b.suspended_at {
      a.suspended_at < b.suspended_at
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
