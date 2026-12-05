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
