// Per-conversation settings: `<store>/sessions/<id>/settings.json`, beside
// the conversation's transcript and `model.json`. The file holds only what
// differs from the defaults — today a conversation's scheduled turns plan,
// under `scheduled_turns` — and is removed once nothing is left in it. It
// lives in the conversation's own directory, so archiving, restoring and
// deleting the conversation carry it, and no host-wide table can keep an
// entry for a conversation that is gone.
//
// Reads are tolerant like the host settings: a missing file is all
// defaults, a malformed field reads as its default, and unknown fields are
// kept on save.

///|
const SessionSettingsFileName = "settings.json"

///|
/// The key a conversation's scheduled turns plan is stored under.
const SessionScheduledTurnsKey = "scheduled_turns"

///|
fn session_settings_file(
  root : @pathx.Absolute,
  session : String,
) -> @pathx.Path {
  root.join("sessions").join(session).join(SessionSettingsFileName).to_path()
}

///|
/// The conversation's stored settings; `{}` when it has none or the file is
/// unreadable.
async fn read_session_settings(
  root : @pathx.Absolute,
  session : String,
) -> Map[String, Json] {
  guard (@fsx.try_read_text(session_settings_file(root, session)) catch {
      _ => None
    })
    is Some(text) &&
    (@json.parse(text) catch { _ => null }) is Object(fields) else {
    return {}
  }
  fields
}

///|
/// Write `fields` as the conversation's settings, or remove the file when
/// nothing differs from the defaults. The conversation's directory must
/// exist: a setting is only stored for a saved conversation.
async fn write_session_settings(
  root : @pathx.Absolute,
  session : String,
  fields : Map[String, Json],
) -> Unit {
  let file = session_settings_file(root, session)
  if fields.is_empty() {
    @fsx.remove_if_exists(file)
  } else {
    @openseek/atomic_file.write_text_atomic(
      file.to_string(),
      Json::object(fields).stringify(indent=2),
    )
  }
}

///|
/// The conversation's scheduled turns plan; `None` while they are off for
/// it, or its stored plan is malformed.
async fn session_scheduled_turn_plan(
  root : @pathx.Absolute,
  session : String,
) -> @protocol.ScheduledTurnPlan? {
  read_session_settings(root, session)
  .get(SessionScheduledTurnsKey)
  .bind(decode_scheduled_turn_plan)
}

///|
/// Store the conversation's scheduled turns plan, or remove it for `None`.
async fn save_session_scheduled_turn_plan(
  root : @pathx.Absolute,
  session : String,
  plan : @protocol.ScheduledTurnPlan?,
) -> Unit {
  let fields = read_session_settings(root, session)
  match plan {
    Some(plan) => fields[SessionScheduledTurnsKey] = ToJson::to_json(plan)
    None => fields.remove(SessionScheduledTurnsKey)
  }
  write_session_settings(root, session, fields)
}

///|
/// Every live conversation that has scheduled turns, by its plan. Archived
/// and deleted conversations are not under `sessions/`, so they have none.
/// A store that cannot be listed contributes nothing.
async fn collect_scheduled_turn_plans() -> Map[
  String,
  @protocol.ScheduledTurnPlan,
] {
  let plans : Map[String, @protocol.ScheduledTurnPlan] = Map([])
  let roots = @session_store.known_roots() catch { _ => [] }
  for root in roots {
    let names = @fs.readdir(root.join("sessions").to_string()) catch {
      _ => continue
    }
    for session in names {
      if !@session_store.safe_session_id(session) || plans.contains(session) {
        continue
      }
      if session_scheduled_turn_plan(root, session) is Some(plan) {
        plans[session] = plan
      }
    }
  }
  plans
}
