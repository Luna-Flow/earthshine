// The tools a durable session uses to manage its counterpart's messages and
// its own memory (see the engine's `luna_tool` package). Two promises to the
// person shape how the transcript shows them: they never learn whether a
// message was read or whether they are muted, so those tools leave no trace
// here at all; a session leaving or rejoining is news for them, so those
// calls read as a quiet notice rather than as a raw tool call; and a message
// the session sent them with `send` reads as its message.

///|
/// Whether a tool call by this name must never be shown: reading a message,
/// muting, unmuting, listing muted messages, ending a turn without a reply
/// (the person sees no reply, as the session chose), the session's own memory
/// (writing, searching, reading, setting a reminder) and its search of its
/// past conversation, and its answer about scheduled turns, which the person
/// is never told. Both the durable record
/// and the live event stream drop these calls and their results. The names
/// these tools had before the glossary rename are kept so that transcripts
/// stored then stay hidden too.
pub fn is_hidden_session_tool(name : String) -> Bool {
  name
  is ("read_message"
  | "read_retracted"
  | "mute"
  | "unmute"
  | "list_muted"
  | "end_turn"
  | "write_memory"
  | "search_memory"
  | "read_memory"
  | "search_journal"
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

///|
/// The message a `send` call delivered to the person, as they see it: what
/// follows the first line of its result (the engine's `luna_tool` writes the
/// session's confirmation there and the message after it, so a long text
/// reads as its summary with the path of the file that holds it). A call
/// still waiting for its result reads as the text it asked to send. A refused
/// call sent nothing and stays an ordinary failed call.
pub fn ToolCall::sent_message(self : ToolCall) -> String? {
  guard self.name == "send" else { return None }
  match self.outcome {
    Done(is_error=false, content~, ..) => {
      let text = content.text()
      guard text.find("\n") is Some(index) else { return None }
      let message = text[index + 1:].to_owned()
      if message.is_blank() {
        None
      } else {
        Some(message)
      }
    }
    Pending(..) => {
      guard self.arguments is Some(arguments) else { return None }
      let parsed = @json.parse(arguments) catch { _ => return None }
      match parsed {
        { "text": String(text), .. } if !text.is_blank() => Some(text)
        _ => None
      }
    }
    _ => None
  }
}
