///|
/// The status a session's stored journal had when the host last listed it,
/// for a row whose session has no engine reporting on this page.
fn Model::listed_life(
  self : Model,
  channel : @interop.ChannelId,
  session : String,
) -> @engine_session.Life? {
  guard self.device_state(channel) is Some(dev) else { return None }
  for item in dev.sessions {
    if item.id == session {
      return item.life.bind(life => {
        @engine_session.Life::parse(
          life.state,
          since_ms=life.since_ms,
          cause=life.cause,
        )
      })
    }
  }
  None
}
