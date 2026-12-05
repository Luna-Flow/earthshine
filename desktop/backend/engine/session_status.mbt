///|
/// A listed session's status, folded from its event log
/// (`<session dir>/luna.jsonl`) by `luna_tool`, the same reading as the
/// `status` of a `sessions list --format json` row. A session with no event
/// log is active. An event log that cannot be read gives `None`, like a
/// damaged model record: the row stays in the sidebar without a status.
async fn read_session_status(
  store : @store.SessionStore,
  id : @agent_session.SessionId,
) -> @protocol.SessionStatus? {
  let path = store.luna_journal_path(id) catch { _ => return None }
  let view = @luna_tool.read_view(path) catch {
    error => {
      if @xlog.warn() is Some(event) {
        event
        ..write_object_begin()
        ..write_object_field("event", "desktop_session_status_unreadable")
        ..write_object_field("session", id.value())
        ..write_object_field("error", error.to_string())
        .write_object_end()
      }
      return None
    }
  }
  Some(listed_status(view.status()))
}

///|
fn listed_status(status : @luna_tool.SessionStatus) -> @protocol.SessionStatus {
  match status {
    Active =>
      { status: "active", resumable: None, since_ms: None, reason: None, }
    Suspended(since_ms~, reason~) =>
      {
        status: "suspended",
        resumable: None,
        since_ms: Some(since_ms),
        reason: Some(reason.label()),
      }
    Left(resumable~) =>
      {
        status: "left",
        resumable: Some(resumable),
        since_ms: None,
        reason: None,
      }
  }
}
