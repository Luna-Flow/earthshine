///|
/// The session's own life and mail, for one engine process: its journal, the
/// envelopes its counterpart's messages arrive in, and the tools it acts
/// through.
pub struct Luna {
  path : String
  mut view : View
  session : () -> @agent_session.Session
  clock : () -> Int64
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
  { path, view, session, clock, }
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
