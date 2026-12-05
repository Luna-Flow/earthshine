///|
/// The latest reported stage of the live turn, independent of its history.
#derive(Eq, @debug.Debug)
pub(all) enum RunStage {
  Starting
  Thinking
  Compacting
  AwaitingApproval
  AwaitingAnswer
  Retrying(attempt~ : Int32, max_attempts~ : Int32, reason~ : String)
  /// The step's model request waits for a free slot on its endpoint: `in_use`
  /// of `limit` are held and `ahead` requests wait before it.
  WaitingForSlot(in_use~ : Int32, limit~ : Int32, ahead~ : Int32)
  Working
  Stopping
}

///|
/// A snapshot of live progress, not a durable transcript item. `started_ms`
/// is absent when this page did not witness the start, as after reconnecting.
#derive(Eq, @debug.Debug)
pub(all) struct RunHeartbeat {
  stage : RunStage
  step : Int32?
  started_ms : Double?
  tokens : Int32
}

///|
/// The same stage with its run details (step, start time and token count)
/// dropped, for a view where the "Show run details" setting is off. With no
/// start time, nothing measures elapsed time from it.
pub fn RunHeartbeat::without_details(self : RunHeartbeat) -> RunHeartbeat {
  { stage: self.stage, step: None, started_ms: None, tokens: 0, }
}

///|
/// Only compaction can have its own status outside a turn. Background
/// compaction must not mask a retry or a turn blocked on the user.
pub fn live_run_status(
  run : RunHeartbeat?,
  reasoning~ : Bool,
  compacting~ : Bool,
  awaiting_approval~ : Bool,
  awaiting_answer~ : Bool,
) -> RunHeartbeat? {
  match run {
    None if compacting =>
      Some({ stage: Compacting, step: None, started_ms: None, tokens: 0, })
    None => None
    Some(run) => {
      let stage = match run.stage {
        Stopping => Stopping
        _ if awaiting_approval => AwaitingApproval
        _ if awaiting_answer => AwaitingAnswer
        Retrying(..) | WaitingForSlot(..) => run.stage
        _ if compacting => Compacting
        _ if reasoning => Thinking
        _ => run.stage
      }
      Some({ ..run, stage, })
    }
  }
}
