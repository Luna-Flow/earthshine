///|
/// Something that happened, which may make an intention due.
#derive(Eq, Debug)
pub(all) enum Happening {
  /// The clock reached this instant.
  Tick(@vocab.Instant)
  /// A message arrived from this counterpart.
  Message(from~ : String)
  /// A tool error with this normalised signature.
  ToolError(sig~ : String)
  /// A path was touched.
  Touched(path~ : String)
}

///|
fn Condition::holds(self : Condition, h : Happening) -> Bool {
  match (self, h) {
    (At(t), Tick(now)) => now >= t
    (OnMessageFrom(a), Message(from~)) => a == from
    (OnToolError(a), ToolError(sig~)) => a == sig
    (OnPath(a), Touched(path~)) => a == path
    _ => false
  }
}

///|
/// The intentions that a happening makes due: not yet fired, not sealed, not
/// planted, and, if `owner` is given, that session's own. The order is the
/// order they were stored in.
pub fn due(
  store : Store,
  happening : Happening,
  owner? : @vocab.SessionId,
) -> Array[@vocab.MemoryId] {
  let out = []
  for m in store.latest() {
    let mine = match owner {
      Some(o) => o == m.owner
      None => true
    }
    if mine && !m.is_sealed && !m.planted {
      if m.kind is Intention(when~, fired=false) && when.holds(happening) {
        out.push(m.id)
      }
    }
  }
  out
}
