///|
/// The session's own life and mail, for one engine process: its journal, the
/// envelopes its counterpart's messages arrive in, its personal memory, and
/// the tools it acts through.
pub struct Luna {
  path : String
  mut view : View
  session : () -> @agent_session.Session
  clock : () -> Int64
  memory : PersonalMemory
}

///|
/// Load the journal at `path` (`<session dir>/luna.jsonl`). `session` returns
/// the live session, which holds every message the envelopes stand for.
pub async fn Luna::load(
  path : String,
  session~ : () -> @agent_session.Session,
  clock~ : () -> Int64,
) -> Luna {
  let view = read_journal(path).fold(init=View::new(), (view, e) => {
    view.apply(e)
  })
  let memory = PersonalMemory::load(
    memory_path(path),
    owner=session().id().value(),
    clock~,
  )
  { path, view, session, clock, memory, }
}

///|
/// The personal memory file beside the journal: `<session dir>/regolith.jsonl`.
fn memory_path(journal : String) -> String {
  match journal.rev_find("/") {
    Some(i) => journal[:i].to_owned() + "/regolith.jsonl"
    None => "regolith.jsonl"
  }
}

///|
/// What comes to mind on its own as `item` is appended to the session (see
/// `PersonalMemory::comes_to_mind`): a turn's `opening` message, an opened
/// envelope, or a failed tool call. Returns a runtime notice, or `None`.
pub async fn Luna::comes_to_mind(
  self : Luna,
  item : @agent_session.SessionItem,
  opening~ : Bool,
) -> String? {
  match item {
    User(message) if opening => {
      let words = match message.delivery() {
        Some(Envelope(..)) => None
        _ => Some(message.content().text())
      }
      self.memory.comes_to_mind(
        Opening(words~, from_counterpart=message.submission_id() is Some(_)),
      )
    }
    Tool(result) if result.tool_name() is ("remember" | "recall" | "remind_me") =>
      None
    Tool(result) if result.is_error() =>
      self.memory.comes_to_mind(ToolFailed(text=result.content().text()))
    Tool(result) if result.tool_name() == "open" =>
      self.memory.comes_to_mind(Opened(text=result.content().text()))
    _ => None
  }
}

///|
/// The journal as folded so far.
pub fn Luna::view(self : Luna) -> View {
  self.view
}

///|
async fn Luna::record(self : Luna, event : LifeEvent) -> Unit {
  append_journal(self.path, event)
  self.view = self.view.apply(event)
}

///|
fn Luna::now(self : Luna) -> Double {
  (self.clock)().to_double()
}

///|
/// How a counterpart's message is delivered when it is appended as event
/// `sequence`. A message sent with "send now" stops the turn and is read at
/// once, unless the session has left or blocks its counterpart: then it is an
/// envelope like any other. Every other message arrives as an envelope, held
/// while the session blocks its counterpart.
pub fn Luna::delivery(
  self : Luna,
  content : @agent_session.Content,
  sequence~ : Int32,
  urgent~ : Bool,
) -> @agent_session.Delivery {
  if urgent && self.view.presence is Present && !self.view.blocked {
    Interrupt
  } else {
    Envelope(
      id="m\{sequence}",
      description=describe(content),
      held=self.view.blocked,
    )
  }
}

///|
/// The plain description an envelope carries: the form of the message, never
/// a judgment of it.
pub fn describe(content : @agent_session.Content) -> String {
  let form = @lagrange.FormFilter::new().describe(content.text())
  let images = content.0.filter(part => part is Image(_)).length()
  match images {
    0 => form
    1 => "\{form}, 1 image"
    n => "\{form}, \{n} images"
  }
}

///|
/// The stored message an envelope stands for, with its delivery.
fn Luna::find(self : Luna, id : String) -> (@agent_session.UserMessage, Bool)? {
  for event in (self.session)().events() {
    if event.item() is User(message) &&
      message.delivery() is Some(Envelope(id=found, held~, ..)) &&
      found == id {
      return Some((message, held))
    }
  }
  None
}

///|
/// The envelopes held while blocking that the session has not asked for yet.
fn Luna::held(self : Luna) -> Array[(String, String)] {
  let held = []
  for event in (self.session)().events() {
    if event.item() is User(message) &&
      message.delivery() is Some(Envelope(id~, description~, held=true)) &&
      !self.view.announced(id) {
      held.push((id, description))
    }
  }
  held
}
