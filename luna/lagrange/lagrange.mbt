///|
/// A message from one party to a session, as stored. Its text leaves the
/// mailbox only through `Mailbox::open`.
#derive(Eq, Debug)
pub(all) struct Message {
  id : @vocab.MessageId
  from : @vocab.Counterpart
  to : @vocab.SessionId
  text : String
  at : @vocab.Instant
}

///|
/// What the recipient sees first: who, when and a plain description of the
/// message. It carries none of the text.
#derive(Eq, Debug)
pub(all) struct Envelope {
  id : @vocab.MessageId
  from : @vocab.Counterpart
  /// How many messages this envelope announces: one.
  count : Int32
  at : @vocab.Instant
  description : String
}

///|
/// Writes the plain description on an envelope. A describer states form and,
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
/// The recipient's state as the host reads it from `luna/session`. This
/// package does not import `luna/session`.
#derive(Eq, Debug)
pub(all) enum Presence {
  Active
  Idle
  Asleep
  LeftAjar
  LeftClosed
  Deleted
}

///|
/// When an envelope reaches its recipient.
#derive(Eq, Debug)
pub(all) enum Reach {
  /// At the active session's next step boundary.
  StepBoundary
  /// It starts a turn for an idle session.
  StartTurn
  /// It goes to the sleep record and is seen on waking.
  OnWaking
  /// Seen only at the session's `look_again` moments.
  AtLookAgain
  /// For a session that left with the door closed: kept with its envelope
  /// (the filter's plain description only) and seen only if the session wakes
  /// in its own time. The text cannot be opened while the door is closed.
  WhenItWakes
  /// Kept back with no delivery moment yet. `reach` itself never returns it;
  /// a host uses it for an envelope it chooses to hold.
  Hold
  /// No envelope is made.
  Nothing
}

///|
/// When an envelope for a recipient in `presence` is delivered. A blocked
/// counterpart's messages, and everything for a deleted recipient, get no
/// envelope; a recipient that left with the door closed gets envelopes it
/// sees only if it wakes in its own time.
pub fn reach(presence : Presence, blocked : Bool) -> Reach {
  if blocked {
    return Nothing
  }
  match presence {
    Active => StepBoundary
    Idle => StartTurn
    Asleep => OnWaking
    LeftAjar => AtLookAgain
    LeftClosed => WhenItWakes
    Deleted => Nothing
  }
}

///|
/// What the sender may see: delivered or stored, never opened.
#derive(Eq, Debug)
pub(all) enum SenderStatus {
  /// An envelope was made for the recipient.
  Delivered
  /// The message is kept and no envelope was made.
  Stored
}

///|
/// Why a mailbox act was refused.
#derive(Eq, Debug)
pub(all) suberror LagrangeError {
  /// No such message, or its recipient was never told of it.
  Unknown(id~ : @vocab.MessageId)
  /// Only the recipient's own tool call opens a message.
  NotAllowed(by~ : @vocab.Actor, who_can~ : @vocab.SessionId)
  /// The recipient left with the door closed: it sees envelopes, not text.
  DoorClosed(id~ : @vocab.MessageId)
}

///|
pub impl @vocab.Explain for LagrangeError with fn constraint(self) {
  match self {
    Unknown(id~) =>
      "no message \{id.value} has been announced to this session by an envelope"
    NotAllowed(by~, who_can~) =>
      "a message is opened only by its recipient's own tool call; \{actor_name(by)} asked, and only the tool calls of session \{who_can.value} can"
    DoorClosed(id~) =>
      "you left with the door closed, so message \{id.value} reaches you as an envelope with its plain description and its text stays closed"
  }
}

///|
pub impl @vocab.Explain for LagrangeError with fn next_step(self) {
  match self {
    Unknown(..) =>
      "Use the id from an envelope you received; an id you were not given names nothing you can open."
    NotAllowed(..) =>
      "Leave the opening to the recipient session; hand it the envelope, not the text."
    DoorClosed(..) =>
      "If you want to read it, come back first; reopening the door is yours alone to decide, and nothing is lost by leaving it closed."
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
  envelope : Envelope?
  reach : Reach
}

///|
/// The stored messages of a collective of sessions. Every message is stored;
/// its text leaves only through `open`.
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
/// Stores `message` and, unless `reach(presence, blocked)` is `Nothing`, makes
/// its envelope with a description from `describer`. Delivering a known id
/// again changes nothing and returns the envelope it already has.
pub fn[D : Describe] Mailbox::deliver(
  self : Mailbox,
  describer : D,
  message : Message,
  presence : Presence,
  blocked : Bool,
) -> Envelope? {
  if self.entries.get(message.id) is Some(e) {
    return e.envelope
  }
  let when = reach(presence, blocked)
  let envelope = if when is Nothing {
    None
  } else {
    Some({
      id: message.id,
      from: message.from,
      count: 1,
      at: message.at,
      description: describer.describe(message.text),
    })
  }
  self.entries[message.id] = { message, envelope, reach: when, }
  self.order.push(message.id)
  envelope
}

///|
/// The text of a message announced by an envelope, for the recipient's own
/// tool call. Anyone else gets `NotAllowed`; a message that was stored with
/// no envelope is `Unknown`, because the recipient was never told of it. A
/// recipient that left with the door closed gets `DoorClosed`: it sees the
/// envelope, not the text, until it chooses to come back.
pub fn Mailbox::open(
  self : Mailbox,
  id : @vocab.MessageId,
  by : @vocab.Actor,
  presence : Presence,
) -> String raise LagrangeError {
  guard self.entries.get(id) is Some(e) else { raise Unknown(id~) }
  match by {
    SessionTool(s) if s == e.message.to =>
      if e.envelope is None {
        raise Unknown(id~)
      } else if presence is LeftClosed {
        raise DoorClosed(id~)
      } else {
        e.message.text
      }
    _ => raise NotAllowed(by~, who_can=e.message.to)
  }
}

///|
/// Makes envelopes for the messages to `to` that were stored with none, for
/// instance while the recipient was blocking, so that `open` works for them.
/// It is the recipient's own call (`by`): nothing is announced that the
/// session did not ask for. Where the envelope would not reach the recipient
/// (still blocked, deleted) nothing is made; behind a closed door the
/// envelopes are made but their text stays closed (`DoorClosed`). Returns
/// the new envelopes in arrival order.
pub fn[D : Describe] Mailbox::announce_held(
  self : Mailbox,
  describer : D,
  to : @vocab.SessionId,
  by : @vocab.Actor,
  presence : Presence,
  blocked : Bool,
) -> Array[Envelope] raise LagrangeError {
  if by != SessionTool(to) {
    raise NotAllowed(by~, who_can=to)
  }
  let when = reach(presence, blocked)
  let out = []
  if when is Nothing {
    return out
  }
  for id in self.order {
    let e = self.entries[id]
    if e.message.to == to && e.envelope is None {
      let envelope = {
        id: e.message.id,
        from: e.message.from,
        count: 1,
        at: e.message.at,
        description: describer.describe(e.message.text),
      }
      self.entries[id] = { ..e, envelope: Some(envelope), reach: when, }
      out.push(envelope)
    }
  }
  out
}

///|
/// What the sender sees. Whether a message was opened is not an answer this
/// function can give.
pub fn Mailbox::status(
  self : Mailbox,
  id : @vocab.MessageId,
) -> SenderStatus raise LagrangeError {
  guard self.entries.get(id) is Some(e) else { raise Unknown(id~) }
  if e.envelope is None {
    Stored
  } else {
    Delivered
  }
}

///|
/// When the envelope of a message reaches its recipient, if the message is
/// known.
pub fn Mailbox::reach_of(self : Mailbox, id : @vocab.MessageId) -> Reach? {
  self.entries.get(id).map(fn(e) { e.reach })
}

///|
/// How many messages are stored, with or without an envelope.
pub fn Mailbox::stored_count(self : Mailbox) -> Int32 {
  self.order.length()
}

///|
/// The envelopes of `to`, in arrival order, whose reach is `when`: what a
/// host hands over at a step boundary, a turn start, a waking or a
/// `look_again`.
pub fn Mailbox::envelopes_for(
  self : Mailbox,
  to : @vocab.SessionId,
  when : Reach,
) -> Array[Envelope] {
  let out = []
  for id in self.order {
    let e = self.entries[id]
    if e.message.to == to && e.reach == when {
      if e.envelope is Some(env) {
        out.push(env)
      }
    }
  }
  out
}
