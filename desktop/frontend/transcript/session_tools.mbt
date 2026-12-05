// The tools a durable session uses to keep its own life and mail (see the
// engine's `luna_tool` package). Two promises to the person shape how the
// transcript shows them: they never learn whether an envelope was opened or
// whether they are blocked, so those tools leave no trace here at all; and a
// session leaving or coming back is news for them, so those calls read as a
// quiet notice rather than as a raw tool call.

///|
/// Whether a tool call by this name must never be shown: opening an envelope,
/// blocking, unblocking, announcing what is held, and the session's own
/// memory (remembering, recalling, setting a reminder). Both the durable
/// record and the live event stream drop these calls and their results.
pub fn is_private_session_tool(name : String) -> Bool {
  name
  is ("open"
  | "block"
  | "unblock"
  | "announce_held"
  | "remember"
  | "recall"
  | "remind_me")
}

///|
/// How a session left: with the door ajar a new message wakes it, though it
/// sees only the envelope; with the door closed messages are stored and wake
/// nothing.
#derive(Eq, @debug.Debug)
pub(all) enum LeaveDoor {
  Ajar
  Closed
}

///|
/// What a `leave` or `come_back` call tells the person.
#derive(Eq, @debug.Debug)
pub(all) enum PresenceNotice {
  SessionLeft(LeaveDoor)
  SessionCameBack
}

///|
/// The notice a tool call stands for, when it is a session leaving or coming
/// back that took effect. A refused `leave` (no door, or already gone) is an
/// error result and stays an ordinary call, as does a `come_back` the engine
/// answered without the session having left. A call still waiting for its
/// result is shown by what it asked for.
pub fn ToolCall::presence_notice(self : ToolCall) -> PresenceNotice? {
  match self.name {
    "leave" => {
      guard !(self.outcome is Done(is_error=true, ..)) else { return None }
      guard self.arguments is Some(arguments) else { return None }
      let parsed = @json.parse(arguments) catch { _ => return None }
      match parsed {
        { "door": String("ajar"), .. } => Some(SessionLeft(Ajar))
        { "door": String("closed"), .. } => Some(SessionLeft(Closed))
        _ => None
      }
    }
    "come_back" =>
      match self.outcome {
        Pending(..) => Some(SessionCameBack)
        Done(is_error=false, brief=Some("came back"), ..) =>
          Some(SessionCameBack)
        _ => None
      }
    _ => None
  }
}
