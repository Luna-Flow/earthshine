// A scheduled turn: a turn the engine starts on a schedule, with no new
// message, as the session's own time (see `luna/session`). Its input is an
// untagged user item whose first line is `ScheduledTurnMarker`; every client
// reads that line to show the turn as the session's own time rather than as
// something the person said, and its activity not as a reply.

///|
/// The first line of the input a scheduled turn starts with.
pub const ScheduledTurnMarker : String = "[scheduled turn]"

///|
/// The input a scheduled turn starts with: the marker line, then `body`.
pub fn scheduled_turn_input(body : String) -> String {
  "\{ScheduledTurnMarker}\n\{body}"
}

///|
/// What a scheduled turn's input says after its marker line, when `text` is
/// one; `None` for anything else.
pub fn scheduled_turn_body(text : String) -> String? {
  if text == ScheduledTurnMarker {
    return Some("")
  }
  match text.strip_prefix("\{ScheduledTurnMarker}\n") {
    Some(body) => Some(body.to_owned())
    None => None
  }
}
