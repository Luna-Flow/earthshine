///|
/// Whether a run of `kind` started by a subagent launcher waits for
/// admission to its model endpoint before its session starts: the kinds the
/// `subagent` tool starts do; a reviewer the parent blocks on, pattern repair
/// and `echo` do not.
fn admitted_kind(kind : Kind) -> Bool {
  kind is (Explore | Review | Worker)
}

///|
/// The file beside `result_file` where a child reports its admission to its
/// launcher: `{"state": "queued", "reason", "ahead"}` while it waits, then
/// `{"state": "admitted"}`.
fn admission_file(result_file : String) -> String {
  "\{result_file}.admission"
}

///|
async fn report_admission(path : String, state : Json) -> Unit {
  @fs.write_text(path, state.stringify(), create_mode=CreateOrTruncate) catch {
    _ => ()
  }
}

///|
/// Wait until the child's session `holder` is admitted to its model
/// endpoint, telling the launcher through `path` while it is queued, and
/// return the place it holds. With model slots switched off it is admitted at
/// once and holds none. The place is the child's until it gives it back or
/// its process ends.
async fn admit_child(
  matches : @argparse.Matches,
  holder~ : String,
  path~ : String,
) -> @luna_slots.Place? {
  guard @luna_slots.SlotSettings::from_env() is Some(settings) else {
    report_admission(path, { "state": "admitted" })
    return None
  }
  let (model, _, api_url) = @setup.session_agent_settings(matches, None)
  let endpoint = @luna_slots.Endpoint::open(
    settings,
    @client.endpoint_url(model, api_url?),
  )
  let place = endpoint.admit(holder, on_queued=waited => {
    report_admission(path, {
      "state": "queued",
      "reason": Json::string(waited.constraint),
      "ahead": Json(waited.ahead),
    })
  })
  report_admission(path, { "state": "admitted" })
  Some(place)
}
