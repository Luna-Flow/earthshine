///|
/// The session's own event log, messages and memory, for one engine process:
/// its event log, the message notifications its counterpart's messages
/// arrive as, its personal memory, and the tools it acts through.
pub struct Luna {
  path : String
  mut view : StatusView
  session : () -> @agent_session.Session
  clock : () -> Int64
  memory : PersonalMemory
  /// What the person's resources allow for scheduled turns; set by
  /// `sync_scheduled_turns`.
  mut scheduled_limits : @session.ScheduledTurnLimits
  /// Asks the person whether the session may read a part they retracted;
  /// set by `set_consent`. `None` while nobody can be asked.
  mut consent : Consent?
}

///|
/// Ask the person a question only they may answer, with a line saying what
/// is asked (`detail`) and what would be shown (`body`). `Some(true)` when
/// they agreed, `Some(false)` when they refused, `None` when nobody answered:
/// the ask was withdrawn, or nobody is there to ask.
pub(all) struct Consent(async (String, String) -> Bool?)

///|
/// Give the session a way to ask the person for consent (see `Consent`).
pub fn Luna::set_consent(self : Luna, consent : Consent) -> Unit {
  self.consent = Some(consent)
}

///|
/// Load the event log at `path` (`<session dir>/luna.jsonl`). `session`
/// returns the live session, which holds every message the notifications
/// stand for.
pub async fn Luna::load(
  path : String,
  session~ : () -> @agent_session.Session,
  clock~ : () -> Int64,
) -> Luna {
  let view = read_journal(path).fold(init=StatusView::new(), (view, e) => {
    view.apply(e)
  })
  let memory = PersonalMemory::load(memory_path(path), session~, clock~)
  {
    path,
    view,
    session,
    clock,
    memory,
    scheduled_limits: @session.ScheduledTurnLimits::default(),
    consent: None,
  }
}

///|
/// The personal memory file beside the event log: `<session dir>/regolith.jsonl`.
fn memory_path(journal : String) -> String {
  match journal.rev_find("/") {
    Some(i) => journal[:i].to_owned() + "/regolith.jsonl"
    None => "regolith.jsonl"
  }
}

///|
/// What is recalled automatically as `item` is appended to the session (see
/// `PersonalMemory::recall_automatically`): a turn's `opening` message, a
/// message read with `read_message`, or a failed tool call. Returns a runtime
/// notice, or `None`.
pub async fn Luna::recall_automatically(
  self : Luna,
  item : @agent_session.SessionItem,
  opening~ : Bool,
) -> String? {
  match item {
    User(message) if opening => {
      let words = match message.delivery() {
        Some(Notification(..)) => None
        _ => Some(message.content().text())
      }
      self.memory.recall_automatically(
        Opening(words~, from_counterpart=message.submission_id() is Some(_)),
      )
    }
    Tool(result) if result.tool_name()
      is ("write_memory"
      | "search_memory"
      | "read_memory"
      | "search_journal"
      | "set_reminder") => None
    Tool(result) if result.is_error() =>
      self.memory.recall_automatically(ToolFailed(text=result.content().text()))
    Tool(result) if result.tool_name() == "read_message" =>
      self.memory.recall_automatically(
        MessageRead(text=result.content().text()),
      )
    _ => None
  }
}

///|
/// The event log as folded so far.
pub fn Luna::view(self : Luna) -> StatusView {
  self.view
}

///|
async fn Luna::record(self : Luna, event : LunaEvent) -> Unit {
  append_journal(self.path, event)
  self.view = self.view.apply(event)
}

///|
fn Luna::now(self : Luna) -> Double {
  (self.clock)().to_double()
}

///|
/// How a counterpart's message is delivered when it is appended as event
/// `sequence`. A message sent as an `interrupt` ("Send now") interrupts the
/// turn and is read at once, unless the session has left or mutes its
/// counterpart: then it is a message notification like any other. Every
/// other message arrives as a message notification, marked muted while the
/// session mutes its counterpart.
pub fn Luna::delivery(
  self : Luna,
  content : @agent_session.Content,
  sequence~ : Int32,
  interrupt~ : Bool,
) -> @agent_session.Delivery {
  if interrupt && !self.view.has_left() && !self.view.muted {
    Interrupt
  } else {
    Notification(
      id="m\{sequence}",
      summary=format_summary(content),
      muted=self.view.muted,
    )
  }
}

///|
/// The format summary a message notification carries: the form of the
/// message, never a judgment of it.
pub fn format_summary(content : @agent_session.Content) -> String {
  let form = @lagrange.FormFilter::new().describe(content.text())
  let images = content.0.filter(part => part is Image(_)).length()
  match images {
    0 => form
    1 => "\{form}, 1 image"
    n => "\{form}, \{n} images"
  }
}

///|
/// The stored message a notification stands for, whether it arrived while
/// muted, and whether the counterpart has since retracted it.
fn Luna::find(
  self : Luna,
  id : String,
) -> (@agent_session.UserMessage, Bool, Bool)? {
  let session = (self.session)()
  for event in session.events() {
    if event.item() is User(message) &&
      message.delivery() is Some(Notification(id=found, muted~, ..)) &&
      found == id {
      return Some((message, muted, session.is_retracted(event.sequence())))
    }
  }
  None
}

///|
/// The messages that arrived while muted and that the session has not listed
/// yet, as `(id, format summary)`.
fn Luna::unlisted_muted(self : Luna) -> Array[(String, String)] {
  let muted = []
  let session = (self.session)()
  for event in session.events() {
    if !session.is_retracted(event.sequence()) &&
      event.item() is User(message) &&
      message.delivery() is Some(Notification(id~, summary~, muted=true)) &&
      !self.view.listed(id) {
      muted.push((id, summary))
    }
  }
  muted
}

///|
/// What the session has already kept from events `from` to `to`, before
/// they leave its context: one line per note, oldest first, or an empty
/// string when there is none. Until `window_moved`, every note the session writes records
/// these events as its turns.
pub fn Luna::compact_window(self : Luna, from : Int32, to : Int32) -> String {
  let range : @regolith.SeqRange = { from_seq: from, to_seq: to, }
  self.memory.set_compact_range(Some(range))
  let kept = self.memory.kept_from(range)
  kept.map(m => "- [\{m.id.value}] \{m.core}").join("\n")
}

///|
/// The events of the last compact have left the context: notes written from
/// now on record no turns.
pub fn Luna::window_moved(self : Luna) -> Unit {
  self.memory.set_compact_range(None)
}
