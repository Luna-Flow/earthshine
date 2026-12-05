///|
/// Where a durable session stands, from the engine's `session_status` event.
/// A session the environment interrupted is suspended, never failed; one that
/// left stays left until it rejoins by itself.
#derive(Eq, Debug)
pub(all) enum SessionStatus {
  Active
  /// Suspended since `since_ms` (unix milliseconds), for `reason`, a short
  /// label such as "rate limited (429) after retries".
  Suspended(since_ms~ : Double?, reason~ : String?)
  /// Left. When `resumable`, a new message starts a turn in which the session
  /// sees only its message notification; otherwise nothing starts one.
  Left(resumable~ : Bool)
}

///|
/// The status a `session_status` event reports, or `None` for any other
/// event or a status this client does not know.
pub fn status_of(event : @wire.Event) -> SessionStatus? {
  guard event is @wire.SessionStatus(status~, resumable~, since_ms~, reason~) else {
    return None
  }
  SessionStatus::parse(status, resumable~, since_ms~, reason~)
}

///|
/// The status a `{status, resumable, since_ms, reason}` report names, as the
/// `session_status` event and a session listing's `status` carry it; `None`
/// for a status this client does not know.
pub fn SessionStatus::parse(
  status : String,
  resumable~ : Bool?,
  since_ms~ : Double?,
  reason~ : String?,
) -> SessionStatus? {
  match status {
    "active" => Some(Active)
    "suspended" => Some(Suspended(since_ms~, reason~))
    "left" => Some(Left(resumable=resumable.unwrap_or(false)))
    _ => None
  }
}

///|
/// The status the engine last reported for this session; `None` before it
/// reported one (a session that has not started an engine on this page).
pub fn State::status(self : State) -> SessionStatus? {
  self.status
}
