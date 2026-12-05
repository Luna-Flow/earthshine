///|
/// Placeholder numbers an experiment must set: where the limit starts, the
/// endpoint's ceiling, and how many consecutive successes earn one more slot.
#derive(Eq, Debug)
pub(all) struct LimiterParams {
  start : Int32
  ceiling : Int32
  increase_after : Int32
}

///|
/// The placeholder parameters for an endpoint with the given ceiling:
/// start at 1, grow after 8 successes in a row.
pub fn LimiterParams::default(ceiling : Int32) -> LimiterParams {
  { start: 1, ceiling, increase_after: 8, }
}

///|
/// What came back from a model call that held a slot.
#derive(Eq, Debug)
pub(all) enum Response {
  /// The call succeeded.
  Ok
  /// A 429.
  TooMany
  /// Any other outcome; it neither grows nor shrinks the limit.
  Other
}

///|
/// An additive-increase, multiplicative-decrease concurrency limiter for one
/// endpoint. A slot is held only while a call is in flight.
pub struct Limiter {
  mut limit : Int32
  mut epoch : Int32
  mut in_flight : Int32
  mut streak : Int32
  params : LimiterParams
}

///|
/// A limiter at `params.start`, clamped to `1..=params.ceiling`.
pub fn Limiter::new(params : LimiterParams) -> Limiter {
  let ceiling = if params.ceiling < 1 { 1 } else { params.ceiling }
  let start = if params.start < 1 {
    1
  } else if params.start > ceiling {
    ceiling
  } else {
    params.start
  }
  {
    limit: start,
    epoch: 0,
    in_flight: 0,
    streak: 0,
    params: { ..params, ceiling, start, },
  }
}

///|
/// Proof that a slot is held, remembering the decrease epoch the call started
/// in. Hand it back to `Limiter::release`.
#derive(Eq, Debug)
pub(all) struct Ticket {
  epoch : Int32
}

///|
/// Takes a slot if one is free. After a 429 shrank the limit below the calls
/// already in flight, nothing is acquired until enough of them are released;
/// none of those calls is cut off.
pub fn Limiter::try_acquire(self : Limiter) -> Ticket? {
  if self.in_flight < self.limit {
    self.in_flight += 1
    Some({ epoch: self.epoch, })
  } else {
    None
  }
}

///|
/// Releases a slot and learns from the response, if there is one. `None`
/// (the call was abandoned or its outcome is unknown) frees the slot and
/// changes nothing else. `TooMany` halves the limit (never below 1) and clears
/// the streak, but only if the call started after the last decrease: a burst
/// of calls that were all in flight when the limit fell reports one overload,
/// so it halves once per window. `Ok` extends the streak and, after
/// `increase_after` in a row, raises the limit by one up to the ceiling;
/// `Other` clears the streak.
pub fn Limiter::release(
  self : Limiter,
  ticket : Ticket,
  response : Response?,
) -> Unit {
  if self.in_flight > 0 {
    self.in_flight -= 1
  }
  match response {
    None => ()
    Some(Ok) => {
      self.streak += 1
      if self.streak >= self.params.increase_after {
        self.streak = 0
        if self.limit < self.params.ceiling {
          self.limit += 1
        }
      }
    }
    Some(TooMany) => {
      self.streak = 0
      if ticket.epoch == self.epoch {
        self.epoch += 1
        self.limit = if self.limit / 2 < 1 { 1 } else { self.limit / 2 }
      }
    }
    Some(Other) => self.streak = 0
  }
}

///|
/// Slots the limiter has not handed out. Zero while over the limit.
pub fn Limiter::free_slots(self : Limiter) -> Int32 {
  if self.limit > self.in_flight {
    self.limit - self.in_flight
  } else {
    0
  }
}

///|
/// A limiter whose state was kept elsewhere, such as in a file that several
/// processes share: `limit`, `epoch` and `streak` as they were saved, with no
/// call in flight. `limit` is clamped to `1..=params.ceiling` and a negative
/// `streak` reads as 0. Slots held by other processes are not counted here:
/// whoever shares the state counts them itself.
pub fn Limiter::restore(
  params : LimiterParams,
  limit~ : Int32,
  epoch~ : Int32,
  streak~ : Int32,
) -> Limiter {
  let fresh = Limiter::new({ ..params, start: limit, })
  fresh.epoch = epoch
  fresh.streak = if streak < 0 { 0 } else { streak }
  fresh
}
