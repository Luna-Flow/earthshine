// The tools a durable session uses to manage its counterpart's messages and
// its own memory (see the engine's `luna_tool` package). Two promises to the
// person shape how the transcript shows them: they never learn whether a
// message was read or whether they are muted, so those tools leave no trace
// here at all; and a session leaving or rejoining is news for them, so those
// calls read as a quiet notice rather than as a raw tool call.

///|
/// Whether a tool call by this name must never be shown: reading a message,
/// muting, unmuting, listing muted messages, ending a turn without a reply
/// (the person sees no reply, as the session chose), the session's own memory
/// (writing, searching, reading, setting a reminder), and its answer about
/// scheduled turns, which the person is never told. Both the durable record
/// and the live event stream drop these calls and their results. The names
/// these tools had before the glossary rename are kept so that transcripts
/// stored then stay hidden too.
pub fn is_hidden_session_tool(name : String) -> Bool {
  name
  is ("read_message"
  | "mute"
  | "unmute"
  | "list_muted"
  | "end_turn"
  | "write_memory"
  | "search_memory"
  | "read_memory"
  | "set_reminder"
  | "set_schedule"
  // Names stored before the glossary rename.
  | "open"
  | "block"
  | "unblock"
  | "announce_held"
  | "remember"
  | "recall"
  | "remind_me")
}

///|
/// What a `leave` or `rejoin` call tells the person. A session that left
/// `resumable` sees only the notification of a new message and may rejoin;
/// one that did not is never started by a message.
#derive(Eq, @debug.Debug)
pub(all) enum PresenceNotice {
  SessionLeft(resumable~ : Bool)
  SessionRejoined
}

///|
/// The notice a tool call stands for, when it is a session leaving or
/// rejoining that took effect. A refused `leave` (no `resumable`, or already
/// gone) is an error result and stays an ordinary call, as does a `rejoin`
/// the engine answered without the session having left. A call still waiting
/// for its result is shown by what it asked for. Calls stored before the
/// glossary rename (`leave` with a `door`, `come_back`) read the same way.
pub fn ToolCall::presence_notice(self : ToolCall) -> PresenceNotice? {
  match self.name {
    "leave" => {
      guard !(self.outcome is Done(is_error=true, ..)) else { return None }
      guard self.arguments is Some(arguments) else { return None }
      let parsed = @json.parse(arguments) catch { _ => return None }
      match parsed {
        { "resumable": True, .. } | { "door": String("ajar"), .. } =>
          Some(SessionLeft(resumable=true))
        { "resumable": False, .. } | { "door": String("closed"), .. } =>
          Some(SessionLeft(resumable=false))
        _ => None
      }
    }
    "rejoin" | "come_back" =>
      match self.outcome {
        Pending(..) => Some(SessionRejoined)
        Done(is_error=false, brief=Some("rejoined" | "came back"), ..) =>
          Some(SessionRejoined)
        _ => None
      }
    _ => None
  }
}
