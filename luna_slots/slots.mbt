///|
/// Why a request or session waits: the endpoint's current limit, how many
/// of what it waits for are held, how many it may hold in all, and how many
/// waiters go before it. `constraint` says it in words.
#derive(Eq, Debug)
pub(all) struct Waited {
  endpoint : String
  limit : Int32
  in_use : Int32
  room : Int32
  ahead : Int32
  constraint : String
}

///|
/// What one look under the state lock decided.
priv enum Attempt {
  Got(index~ : Int32, file~ : @fs.File, epoch~ : Int32)
  Wait(Waited)
}

///|
/// One look: take one of `kind` for `holder` if the room allows and no
/// waiter of higher priority, or of equal priority that has waited longer,
/// is due first; otherwise enter (or stay among) the waiters.
async fn Endpoint::attempt(
  self : Endpoint,
  kind : Kind,
  holder : String,
  priority : @vocab.Priority,
  since : Int64,
  waiting : Ref[Waiting?],
) -> Attempt {
  self.locked(() => {
    let state = self.read_state()
    let in_use = self.count(kind)
    let room = match kind {
      Slot => state.limit
      Place => place_room(state.limit, self.settings.factor)
    }
    let others = self.waiters(kind, except=holder)
    let me : @resource.SuspendedSession = {
      id: { value: holder, },
      priority,
      suspended_at: { ms: since, },
    }
    let candidates = [..others, me]
    let chosen = @resource.resume_order(candidates, room - in_use)
    if chosen.contains(me.id) &&
      self.take(kind, holder, held=in_use + 1, room~) is Some((index, file)) {
      if waiting.val is Some(entry) {
        waiting.val = None
        entry.leave()
      }
      return Got(index~, file~, epoch=state.epoch)
    }
    if waiting.val is None {
      waiting.val = Some(self.enter_waiting(kind, holder, priority, since))
    }
    let order = @resource.resume_order(candidates, candidates.length())
    let ahead = order.search(me.id).unwrap_or(others.length())
    let constraint = match kind {
      Slot =>
        "\{in_use} of the endpoint's \{state.limit} model slots are in use and \{ahead} requests wait before this one"
      Place =>
        match
          @resource.admit(state.limit, self.settings.factor, in_use, ahead) {
          Wait(constraint~) => constraint
          Admit =>
            "\{ahead} sessions are queued before this one for the endpoint's \{room} places"
        }
    }
    Wait({
      endpoint: self.key,
      limit: state.limit,
      in_use,
      room,
      ahead,
      constraint,
    })
  })
}

///|
/// Look until `kind` is got, telling `on_wait` whenever why it waits
/// changes. Waiting spends nothing; cancelling the wait leaves the waiters
/// at once (the lock on its entry goes with its file).
async fn Endpoint::wait_for(
  self : Endpoint,
  kind : Kind,
  holder : String,
  priority : @vocab.Priority,
  on_wait : async (Waited) -> Unit,
) -> (Int32, @fs.File, Int32) {
  let since = @env.now().reinterpret_as_int64()
  let waiting : Ref[Waiting?] = { val: None, }
  defer (if waiting.val is Some(entry) { entry.file.close() })
  let mut told : Waited? = None
  for round = 0; ; round = round + 1 {
    match self.attempt(kind, holder, priority, since, waiting) {
      Got(index~, file~, epoch~) => return (index, file, epoch)
      Wait(waited) => {
        if told != Some(waited) {
          told = Some(waited)
          on_wait(waited)
        }
        // A little spread, so waiters that looked together do not come back
        // together.
        let poll = self.settings.poll_ms
        let spread = ((since + round.to_int64()) % (poll / 2 + 1).to_int64()).to_int()
        @async.sleep(poll + spread)
      }
    }
  }
}

///|
/// A model slot held by one request. Give it back with `Held::release`
/// exactly once; a process that ends without doing so gives it back by
/// ending.
pub struct Held {
  priv endpoint : Endpoint
  holder : String
  index : Int32
  priv file : @fs.File
  priv epoch : Int32
  priv mut open : Bool
}

///|
/// Take a model slot on this endpoint for `holder` (unique among the slots
/// and waiters of the machine), waiting as long as it takes. `on_wait` is
/// told why whenever that changes.
pub async fn Endpoint::acquire(
  self : Endpoint,
  holder : String,
  priority~ : @vocab.Priority = @vocab.Priority::default(),
  on_wait~ : (Waited) -> Unit = _ => (),
) -> Held {
  let (index, file, epoch) = self.wait_for(Slot, holder, priority, waited => {
    on_wait(waited)
  })
  { endpoint: self, holder, index, file, epoch, open: true, }
}

///|
/// Give the slot back and teach the limiter what came of the request:
/// `Some(TooMany)` halves the limit once per window, `Some(Ok)` counts
/// toward one more slot, `None` (abandoned, outcome unknown) changes
/// nothing. A second call does nothing. Not cancellable.
pub async fn Held::release(self : Held, response : @resource.Response?) -> Unit {
  guard self.open else { return }
  self.open = false
  defer self.file.close()
  @async.protect_from_cancel(() => {
    self.endpoint.locked(() => {
      self.endpoint.give_back(Slot, self.holder, self.index, self.file)
      guard response is Some(response) else { return }
      let state = self.endpoint.read_state()
      let limiter = @resource.Limiter::restore(
        self.endpoint.settings.params,
        limit=state.limit,
        epoch=state.epoch,
        streak=state.streak,
      )
      limiter.release({ epoch: self.epoch, }, Some(response))
      self.endpoint.write_state({
        limit: limiter.limit,
        epoch: limiter.epoch,
        streak: limiter.streak,
      })
    })
  }) catch {
    // The slot is free once the file is closed whatever failed; only the
    // ledger line or the limiter's lesson is lost.
    _ => ()
  }
}

///|
/// An admission place held by one session.
pub struct Place {
  priv endpoint : Endpoint
  holder : String
  index : Int32
  priv file : @fs.File
  priv mut open : Bool
}

///|
/// Admit the session `holder` to run on this endpoint, waiting in its
/// queue until there is room: at most `limit * factor` sessions hold a
/// place at once, and room that returns goes to the waiters by priority and
/// then in the order they came. `on_queued` is told why it waits whenever
/// that changes.
pub async fn Endpoint::admit(
  self : Endpoint,
  holder : String,
  priority~ : @vocab.Priority = @vocab.Priority::default(),
  on_queued~ : async (Waited) -> Unit = _ => (),
) -> Place {
  let (index, file, _) = self.wait_for(Place, holder, priority, on_queued)
  { endpoint: self, holder, index, file, open: true, }
}

///|
/// Give the place back. A second call does nothing. Not cancellable.
pub async fn Place::leave(self : Place) -> Unit {
  guard self.open else { return }
  self.open = false
  defer self.file.close()
  @async.protect_from_cancel(() => {
    self.endpoint.locked(() => {
      self.endpoint.give_back(Place, self.holder, self.index, self.file)
    })
  }) catch {
    _ => ()
  }
}
