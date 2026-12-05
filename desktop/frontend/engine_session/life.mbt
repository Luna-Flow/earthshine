///|
/// Where a durable session stands in its own life, from the engine's
/// `session_life` event. A session the environment interrupted is asleep,
/// never failed; one that left stays left until it comes back by itself.
#derive(Eq, Debug)
pub(all) enum Life {
  Awake
  /// Asleep since `since_ms` (unix milliseconds), for `cause`, a short label
  /// such as "rate limited (429) after retries".
  Asleep(since_ms~ : Double?, cause~ : String?)
  /// Left; a new message wakes it to see only its envelope.
  LeftAjar
  /// Left; nobody can wake it.
  LeftClosed
}

///|
/// The life a `session_life` event reports, or `None` for any other event
/// or a state this client does not know.
pub fn life_of(event : @wire.Event) -> Life? {
  guard event is @wire.SessionLife(state~, since_ms~, cause~) else {
    return None
  }
  Life::parse(state, since_ms~, cause~)
}

///|
/// The life a `{state, since_ms, cause}` report names, as the `session_life`
/// event and a session listing's `life` carry it; `None` for a state this
/// client does not know.
pub fn Life::parse(
  state : String,
  since_ms~ : Double?,
  cause~ : String?,
) -> Life? {
  match state {
    "awake" => Some(Awake)
    "asleep" => Some(Asleep(since_ms~, cause~))
    "left_ajar" => Some(LeftAjar)
    "left_closed" => Some(LeftClosed)
    _ => None
  }
}

///|
/// The life the engine last reported for this session; `None` before it
/// reported one (a session that has not started an engine on this page).
pub fn State::life(self : State) -> Life? {
  self.life
}
