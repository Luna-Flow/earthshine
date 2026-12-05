///|
/// One thing a session used.
#derive(Eq, Debug)
pub(all) enum Use {
  /// Steps of model calls taken.
  ModelCall(steps~ : Int32)
  /// A machine job that ran for `ran` on `cores` and `mem_mb`.
  Job(cores~ : Int32, mem_mb~ : Int32, ran~ : @vocab.Span)
  /// The size of the session's working trees now, in bytes. A level, not a
  /// flow: the latest figure replaces the earlier.
  Disk(bytes~ : Int64)
}

///|
/// A session's own use, in totals.
#derive(Eq, Debug)
pub(all) struct Totals {
  steps : Int32
  core_ms : Int64
  mem_mb_ms : Int64
  disk_bytes : Int64
}

///|
/// What a session may see: its own use and the free room in total. No
/// measure of how well any session has done, and no figure for any other
/// session.
#derive(Eq, Debug)
pub(all) struct View {
  own : Totals
  free_slots : Int32
  free_cores : Double
  free_mem_mb : Int32
}

///|
/// Use per session. Waiting and being suspended for insufficient resources are not use and are
/// never recorded here.
pub struct Ledger {
  priv totals : Map[@vocab.SessionId, Totals]
}

///|
/// An empty ledger.
pub fn Ledger::new() -> Ledger {
  { totals: {}, }
}

///|
fn zero() -> Totals {
  { steps: 0, core_ms: 0L, mem_mb_ms: 0L, disk_bytes: 0L, }
}

///|
/// Adds `use_` to the session's totals.
pub fn Ledger::record(
  self : Ledger,
  session : @vocab.SessionId,
  use_ : Use,
) -> Unit {
  let t = self.totals.get(session).unwrap_or_else(zero)
  self.totals[session] = match use_ {
    ModelCall(steps~) => { ..t, steps: t.steps + steps, }
    Job(cores~, mem_mb~, ran~) =>
      {
        ..t,
        core_ms: t.core_ms + cores.to_int64() * ran.ms,
        mem_mb_ms: t.mem_mb_ms + mem_mb.to_int64() * ran.ms,
      }
    Disk(bytes~) => { ..t, disk_bytes: bytes, }
  }
}

///|
/// The view for `session`: its own totals and the free room in total.
pub fn Ledger::view(
  self : Ledger,
  session : @vocab.SessionId,
  free_slots : Int32,
  measured : Measured,
) -> View {
  {
    own: self.totals.get(session).unwrap_or_else(zero),
    free_slots,
    free_cores: measured.free_cores,
    free_mem_mb: measured.free_mem_mb,
  }
}

///|
/// One change to the holding of model slots and admission places on an
/// endpoint, as its ledger records it. Waiting is not recorded: it is not use.
#derive(Eq, Debug)
pub(all) enum SlotEvent {
  /// A model request took a slot.
  Acquired
  /// The request that held a slot gave it back.
  Released
  /// A slot whose holder ended without giving it back (its process exited
  /// or crashed) was found free and taken over.
  Reclaimed
  /// A session took an admission place.
  Admitted
  /// A session gave its admission place back.
  Left
  /// A place whose holder ended without giving it back was found free.
  PlaceReclaimed
}

///|
/// The totals of an endpoint's slot ledger. The accounting has no remainder
/// when every slot and place taken was given back or reclaimed, apart from
/// those held now.
#derive(Eq, Debug)
pub(all) struct SlotBalance {
  acquired : Int32
  released : Int32
  reclaimed : Int32
  admitted : Int32
  left : Int32
  places_reclaimed : Int32
}

///|
/// The balance of no events.
pub fn SlotBalance::empty() -> SlotBalance {
  {
    acquired: 0,
    released: 0,
    reclaimed: 0,
    admitted: 0,
    left: 0,
    places_reclaimed: 0,
  }
}

///|
/// The balance after `event`.
pub fn SlotBalance::add(self : SlotBalance, event : SlotEvent) -> SlotBalance {
  match event {
    Acquired => { ..self, acquired: self.acquired + 1, }
    Released => { ..self, released: self.released + 1, }
    Reclaimed => { ..self, reclaimed: self.reclaimed + 1, }
    Admitted => { ..self, admitted: self.admitted + 1, }
    Left => { ..self, left: self.left + 1, }
    PlaceReclaimed => { ..self, places_reclaimed: self.places_reclaimed + 1, }
  }
}

///|
/// The balance of `events`, in order.
pub fn SlotBalance::of(events : Array[SlotEvent]) -> SlotBalance {
  events.fold(init=SlotBalance::empty(), SlotBalance::add)
}

///|
/// Slots the ledger says are held: taken and neither given back nor
/// reclaimed.
pub fn SlotBalance::slots_held(self : SlotBalance) -> Int32 {
  self.acquired - self.released - self.reclaimed
}

///|
/// Admission places the ledger says are held.
pub fn SlotBalance::places_held(self : SlotBalance) -> Int32 {
  self.admitted - self.left - self.places_reclaimed
}

///|
/// The remainder against what is observed held now: slots and places the
/// ledger counts as held minus `slots_in_use` and `places_in_use`. Both are
/// zero when the accounting balances.
pub fn SlotBalance::remainder(
  self : SlotBalance,
  slots_in_use~ : Int32,
  places_in_use~ : Int32,
) -> (Int32, Int32) {
  (self.slots_held() - slots_in_use, self.places_held() - places_in_use)
}
