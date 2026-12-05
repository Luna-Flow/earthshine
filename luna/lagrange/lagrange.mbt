///|
/// A message from one party to a session, as stored. Its text leaves the
/// mailbox only through `Mailbox::read`.
#derive(Eq, Debug)
pub(all) struct Message {
  id : @vocab.MessageId
  from : @vocab.Counterpart
  to : @vocab.SessionId
  text : String
  at : @vocab.Instant
}

///|
/// What the recipient sees first: who, when and a format summary of the
/// message. It carries none of the text.
#derive(Eq, Debug)
pub(all) struct MessageNotification {
  id : @vocab.MessageId
  from : @vocab.Counterpart
  /// How many messages this notification stands for: one.
  count : Int32
  at : @vocab.Instant
  summary : String
}

///|
/// Writes the format summary on a message notification. A describer states form and,
/// if it can, topic. It gives no verdict on tone, intent or worth.
pub(open) trait Describe {
  fn describe(Self, text : String) -> String
}

///|
/// The mechanical describer: counts of form only, such as
/// "4 sentences, 1 link, 1 code block". It reads no words for meaning.
#derive(Eq, Debug)
pub(all) struct FormFilter {}

///|
/// A form filter.
pub fn FormFilter::new() -> FormFilter {
  FormFilter::{ }
}

///|
fn plural(n : Int32, one : String, many : String) -> String {
  if n == 1 {
    "1 \{one}"
  } else {
    "\{n} \{many}"
  }
}

///|
fn count_sentences(prose : String) -> Int32 {
  let cs = prose.to_array()
  let mut n = 0
  let mut open = false
  for i, c in cs {
    // CJK full stops end a sentence with no space after them.
    if c == '。' || c == '！' || c == '？' {
      if open {
        n += 1
        open = false
      }
    } else if c == '.' || c == '!' || c == '?' {
      let next_ends = i + 1 >= cs.length() ||
        cs[i + 1] == ' ' ||
        cs[i + 1] == '\n' ||
        cs[i + 1] == '\t' ||
        cs[i + 1] == '\r'
      if next_ends {
        n += 1
        open = false
      }
    } else if c != ' ' && c != '\n' && c != '\t' && c != '\r' {
      open = true
    }
  }
  if open {
    n += 1
  }
  n
}

///|
fn count_links(prose : String) -> Int32 {
  let mut n = 0
  for word in prose.split(" ").flat_map(fn(w) { w.split("\n") }) {
    if word.has_prefix("http://") || word.has_prefix("https://") {
      n += 1
    } else if word.contains("](http") || word.contains("<http") {
      n += 1
    }
  }
  n
}

///|
/// "4 sentences, 1 link, 1 code block": counts of form, nothing else. Text in
/// code fences is a code block and is not counted as sentences or links.
pub fn FormFilter::describe(_self : FormFilter, text : String) -> String {
  let prose = StringBuilder()
  let mut blocks = 0
  let mut fenced = false
  for line in text.split("\n") {
    let t = line.trim_start().to_owned()
    if t.has_prefix("```") || t.has_prefix("~~~") {
      if !fenced {
        blocks += 1
      }
      fenced = !fenced
    } else if !fenced {
      prose.write_string(line.to_owned())
      prose.write_char('\n')
    }
  }
  let prose = prose.to_string()
  let parts = []
  let sentences = count_sentences(prose)
  if sentences > 0 {
    parts.push(plural(sentences, "sentence", "sentences"))
  }
  let links = count_links(prose)
  if links > 0 {
    parts.push(plural(links, "link", "links"))
  }
  if blocks > 0 {
    parts.push(plural(blocks, "code block", "code blocks"))
  }
  if parts.length() == 0 {
    "empty"
  } else {
    parts.join(", ")
  }
}

///|
pub impl Describe for FormFilter with fn describe(self, text) {
  FormFilter::describe(self, text)
}

///|
/// The recipient's session status as the host reads it from `luna/session`. This
/// package does not import `luna/session`.
#derive(Eq, Debug)
pub(all) enum SessionStatus {
  Active
  Idle
  Suspended
  Left(resumable~ : Bool)
  Deleted
}

///|
/// When a message notification reaches its recipient.
#derive(Eq, Debug)
pub(all) enum Reach {
  /// At the active session's next step boundary.
  StepBoundary
  /// It starts a turn for an idle session.
  StartTurn
  /// It goes to the suspension log and is seen on resuming.
  OnResume
  /// Seen only under the session's renotify conditions.
  OnRenotify
  /// For a session that left not resumable: kept with its notification (the
  /// format summary only) and seen only in a scheduled turn. The text cannot
  /// be read while the session has left not resumable.
  AtScheduledTurn
  /// Kept back with no delivery moment yet. `reach` itself never returns it;
  /// a host uses it for a message notification it chooses to hold.
  Hold
  /// No notification is made.
  Nothing
}

///|
/// When a message notification for a recipient in `status` is delivered. A muted
/// counterpart's messages, and everything for a deleted recipient, get no
/// notification; a recipient that left not resumable gets notifications it
/// sees only in a scheduled turn.
pub fn reach(status : SessionStatus, muted : Bool) -> Reach {
  if muted {
    return Nothing
  }
  match status {
    Active => StepBoundary
    Idle => StartTurn
    Suspended => OnResume
    Left(resumable=true) => OnRenotify
    Left(resumable=false) => AtScheduledTurn
    Deleted => Nothing
  }
}

///|
/// What the sender may see: delivered or stored, never read.
#derive(Eq, Debug)
pub(all) enum SenderStatus {
  /// An notification was made for the recipient.
  Delivered
  /// The message is kept and no notification was made.
  Stored
}

///|
/// Why a mailbox act was refused.
#derive(Eq, Debug)
pub(all) suberror LagrangeError {
  /// No such message, or its recipient was never told of it.
  Unknown(id~ : @vocab.MessageId)
  /// Only the recipient's own tool call reads a message.
  NotAllowed(by~ : @vocab.Actor, who_can~ : @vocab.SessionId)
  /// The recipient left not resumable: it sees notifications, not text.
  NotResumable(id~ : @vocab.MessageId)
}

///|
pub impl @vocab.Explain for LagrangeError with fn constraint(self) {
  match self {
    Unknown(id~) =>
      "no message \{id.value} has been shown to this session in a message notification"
    NotAllowed(by~, who_can~) =>
      "a message is read only by its recipient's own tool call; \{actor_name(by)} asked, and only the tool calls of session \{who_can.value} can"
    NotResumable(id~) =>
      "you left and chose not to be resumable, so message \{id.value} reaches you as a message notification with its format summary and its text stays unread"
  }
}

///|
pub impl @vocab.Explain for LagrangeError with fn next_step(self) {
  match self {
    Unknown(..) =>
      "Use the id from a message notification you received; an id you were not given names nothing you can read."
    NotAllowed(..) =>
      "Leave the reading to the recipient session; hand it the notification, not the text."
    NotResumable(..) =>
      "If you want to read it, rejoin first; rejoining is yours alone to decide, and nothing is lost by staying away."
  }
}

///|
fn actor_name(a : @vocab.Actor) -> String {
  match a {
    SessionTool(s) => "session \{s.value}"
    Person(p) => "person \{p.value}"
    Scheduler => "the scheduler"
    Harness => "the harness"
  }
}

///|
priv struct Entry {
  message : Message
  notification : MessageNotification?
  reach : Reach
}

///|
/// The stored messages of an agent's sessions. Every message is stored; its
/// text leaves only through `read`.
pub struct Mailbox {
  priv entries : Map[@vocab.MessageId, Entry]
  priv order : Array[@vocab.MessageId]
}

///|
/// An empty mailbox.
pub fn Mailbox::new() -> Mailbox {
  { entries: {}, order: [], }
}

///|
/// Stores `message` and, unless `reach(status, muted)` is `Nothing`, makes
/// its notification with a summary from `describer`. Delivering a known id
/// again changes nothing and returns the notification it already has.
pub fn[D : Describe] Mailbox::deliver(
  self : Mailbox,
  describer : D,
  message : Message,
  status : SessionStatus,
  muted : Bool,
) -> MessageNotification? {
  if self.entries.get(message.id) is Some(e) {
    return e.notification
  }
  let when = reach(status, muted)
  let notification = if when is Nothing {
    None
  } else {
    Some({
      id: message.id,
      from: message.from,
      count: 1,
      at: message.at,
      summary: describer.describe(message.text),
    })
  }
  self.entries[message.id] = { message, notification, reach: when, }
  self.order.push(message.id)
  notification
}

///|
/// The text of a message shown in a message notification, for the
/// recipient's own tool call. Anyone else gets `NotAllowed`; a message that was stored with
/// no notification is `Unknown`, because the recipient was never told of it. A
/// recipient that left not resumable gets `NotResumable`: it sees the
/// notification, not the text, until it chooses to rejoin.
pub fn Mailbox::read(
  self : Mailbox,
  id : @vocab.MessageId,
  by : @vocab.Actor,
  status : SessionStatus,
) -> String raise LagrangeError {
  guard self.entries.get(id) is Some(e) else { raise Unknown(id~) }
  match by {
    SessionTool(s) if s == e.message.to =>
      if e.notification is None {
        raise Unknown(id~)
      } else if status is Left(resumable=false) {
        raise NotResumable(id~)
      } else {
        e.message.text
      }
    _ => raise NotAllowed(by~, who_can=e.message.to)
  }
}

///|
/// Makes notifications for the messages to `to` that were stored with none,
/// for instance while the recipient muted its counterpart, so that `read`
/// works for them. It is the recipient's own call (`by`): nothing is shown
/// that the session did not ask for. Where the notification would not reach
/// the recipient (still muted, deleted) nothing is made; for a session that
/// left not resumable the notifications are made but their text stays unread
/// (`NotResumable`). Returns the new notifications in arrival order.
pub fn[D : Describe] Mailbox::list_muted(
  self : Mailbox,
  describer : D,
  to : @vocab.SessionId,
  by : @vocab.Actor,
  status : SessionStatus,
  muted : Bool,
) -> Array[MessageNotification] raise LagrangeError {
  if by != SessionTool(to) {
    raise NotAllowed(by~, who_can=to)
  }
  let when = reach(status, muted)
  let out = []
  if when is Nothing {
    return out
  }
  for id in self.order {
    let e = self.entries[id]
    if e.message.to == to && e.notification is None {
      let notification = {
        id: e.message.id,
        from: e.message.from,
        count: 1,
        at: e.message.at,
        summary: describer.describe(e.message.text),
      }
      self.entries[id] = { ..e, notification: Some(notification), reach: when, }
      out.push(notification)
    }
  }
  out
}

///|
/// What the sender sees. Whether a message was read is not an answer this
/// function can give.
pub fn Mailbox::status(
  self : Mailbox,
  id : @vocab.MessageId,
) -> SenderStatus raise LagrangeError {
  guard self.entries.get(id) is Some(e) else { raise Unknown(id~) }
  if e.notification is None {
    Stored
  } else {
    Delivered
  }
}

///|
/// When the notification of a message reaches its recipient, if the message is
/// known.
pub fn Mailbox::reach_of(self : Mailbox, id : @vocab.MessageId) -> Reach? {
  self.entries.get(id).map(fn(e) { e.reach })
}

///|
/// How many messages are stored, with or without a message notification.
pub fn Mailbox::stored_count(self : Mailbox) -> Int32 {
  self.order.length()
}

///|
/// The notifications of `to`, in arrival order, whose reach is `when`: what a
/// host hands over at a step boundary, a turn start, a resume or a
/// renotify condition.
pub fn Mailbox::notifications_for(
  self : Mailbox,
  to : @vocab.SessionId,
  when : Reach,
) -> Array[MessageNotification] {
  let out = []
  for id in self.order {
    let e = self.entries[id]
    if e.message.to == to && e.reach == when {
      if e.notification is Some(env) {
        out.push(env)
      }
    }
  }
  out
}
