///|
/// Something that happened, which may make a reminder due.
#derive(Eq, Debug)
pub(all) enum TriggerEvent {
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
fn Condition::holds(self : Condition, h : TriggerEvent) -> Bool {
  match (self, h) {
    (At(t), Tick(now)) => now >= t
    (OnMessageFrom(a), Message(from~)) => a == from
    (OnToolError(a), ToolError(sig~)) => a == sig
    (OnPath(a), Touched(path~)) => a == path
    _ => false
  }
}

///|
/// The reminders that an event makes due: not yet shown, not disabled, not
/// injected, and, if `owner` is given, that session's own. The order is the
/// order they were stored in.
pub fn due(
  store : Store,
  event : TriggerEvent,
  owner? : @vocab.SessionId,
) -> Array[@vocab.MemoryId] {
  let out = []
  for m in store.latest() {
    let mine = match owner {
      Some(o) => o == m.owner
      None => true
    }
    if mine && !m.is_disabled && !m.injected {
      if m.kind is Reminder(when~, shown=false) && when.holds(event) {
        out.push(m.id)
      }
    }
  }
  out
}
