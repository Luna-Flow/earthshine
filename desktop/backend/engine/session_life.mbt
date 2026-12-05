///|
/// Where a listed session stands, folded from its life journal
/// (`<session dir>/luna.jsonl`) by `luna_tool`, the same reading as the
/// `life` of a `sessions list --format json` row. A session with no journal
/// is awake. A journal that cannot be read gives `None`, like a damaged model
/// record: the row stays in the sidebar without a status.
async fn read_session_life(
  store : @store.SessionStore,
  id : @agent_session.SessionId,
) -> @protocol.SessionLife? {
  let path = store.luna_journal_path(id) catch { _ => return None }
  let view = @luna_tool.read_view(path) catch {
    error => {
      if @xlog.warn() is Some(event) {
        event
        ..write_object_begin()
        ..write_object_field("event", "desktop_session_life_unreadable")
        ..write_object_field("session", id.value())
        ..write_object_field("error", error.to_string())
        .write_object_end()
      }
      return None
    }
  }
  Some(listed_life(view.life()))
}

///|
fn listed_life(life : @luna_tool.Life) -> @protocol.SessionLife {
  { state: life.state, since_ms: life.since_ms, cause: life.cause, }
}
