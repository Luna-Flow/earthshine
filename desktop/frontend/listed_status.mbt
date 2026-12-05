///|
/// The status a session's stored event log had when the host last listed it,
/// for a row whose session has no engine reporting on this page.
fn Model::listed_status(
  self : Model,
  channel : @interop.ChannelId,
  session : String,
) -> @engine_session.SessionStatus? {
  guard self.device_state(channel) is Some(dev) else { return None }
  for item in dev.sessions {
    if item.id == session {
      return item.status.bind(status => {
        @engine_session.SessionStatus::parse(
          status.status,
          resumable=status.resumable,
          since_ms=status.since_ms,
          reason=status.reason,
        )
      })
    }
  }
  None
}
