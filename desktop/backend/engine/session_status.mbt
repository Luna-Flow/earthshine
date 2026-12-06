///|
/// A listed session's event log (`<session dir>/luna.jsonl`) as `luna_tool`
/// folds it: the same reading as the `status` of a `sessions list --format
/// json` row, and its scheduled turns. A session with no event
/// log is active. An event log that cannot be read gives `None`, like a
/// damaged model record: the row stays in the sidebar without a status.
async fn read_status_view(
  store : @store.SessionStore,
  id : @agent_session.SessionId,
) -> @luna_tool.StatusView? {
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
  Some(view)
}

///|
/// A listed session's scheduled turns, from its event log's view; `None`
/// when they were never given and none ever ran.
fn listed_scheduled_turns(
  view : @luna_tool.StatusView,
) -> @protocol.ScheduledTurnState? {
  let (answer, every_ms) : (String, Double?) = match view.scheduled_turns {
    Off(..) => ("off", None)
    Unanswered(offer_turn=false, ..) => ("offered", None)
    Unanswered(offer_turn=true, ..) => ("offer_running", None)
    Answered(schedule=Every(span), ..) => ("every", Some(span.ms.to_double()))
    Answered(schedule=Declined, ..) => ("declined", None)
  }
  let starts = view.scheduled_starts
  if answer == "off" && starts.is_empty() {
    return None
  }
  let keep = @protocol.max_scheduled_turn_starts
  Some({
    answer,
    every_ms,
    running: view.scheduled_running,
    starts: if starts.length() > keep {
      starts[starts.length() - keep:].to_owned()
    } else {
      starts
    },
  })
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
