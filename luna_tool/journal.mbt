///|
/// One entry of a session's life journal, `<session dir>/luna.jsonl`.
///
/// The journal records what a session did with its own life and its mail:
/// leaving and coming back, blocking, asking for held envelopes, and its
/// unscored notes. Only the session's own tool calls write it. Times are unix
/// milliseconds, written as JSON numbers.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum LifeEvent {
  Left(at~ : Double, door~ : Door, words~ : String?)
  CameBack(at~ : Double)
  Blocked(at~ : Double)
  Unblocked(at~ : Double)
  Announced(at~ : Double, ids~ : Array[String])
  Noted(at~ : Double, text~ : String)
  /// The environment ended a turn (see `sleep.mbt`): the session is asleep,
  /// not failed, until its next turn wakes it.
  Slept(at~ : Double, cause~ : SleepCause)
  /// The next turn woke the session.
  Woke(at~ : Double)
  /// A turn started on `model` at `endpoint`, which differs from the last
  /// model recorded (or none was).
  RanOn(at~ : Double, endpoint~ : String, model~ : String)
}

///|
/// Whether a session that left can be woken by its counterpart's messages.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum Door {
  /// A new message wakes the session, which sees only its envelope and may
  /// come back.
  Ajar
  /// Nobody can wake the session. Messages are stored with their plain
  /// description.
  Closed
}

///|
/// Where a session stands with its counterpart.
#derive(Eq, Debug)
pub(all) enum Presence {
  Present
  Left(Door)
}

///|
/// The journal folded: the session's presence, whether it blocks its
/// counterpart, which held envelopes it asked for, since when and why it
/// sleeps, and the model its last turn ran on (`(endpoint, model)`).
#derive(Debug)
pub struct View {
  presence : Presence
  blocked : Bool
  announced : Array[String]
  notes : Int32
  asleep : (Double, SleepCause)?
  model : (String, String)?
}

///|
/// The view of an empty journal: present, not blocking, no notes.
pub fn View::new() -> View {
  {
    presence: Present,
    blocked: false,
    announced: [],
    notes: 0,
    asleep: None,
    model: None,
  }
}

///|
/// Apply one journal entry.
pub fn View::apply(self : View, event : LifeEvent) -> View {
  match event {
    Left(door~, ..) => { ..self, presence: Left(door), }
    CameBack(_) => { ..self, presence: Present, }
    Blocked(_) => { ..self, blocked: true, }
    Unblocked(_) => { ..self, blocked: false, }
    Announced(ids~, ..) => { ..self, announced: [..self.announced, ..ids], }
    Noted(_) => { ..self, notes: self.notes + 1, }
    Slept(at~, cause~) => { ..self, asleep: Some((at, cause)), }
    Woke(_) => { ..self, asleep: None, }
    RanOn(endpoint~, model~, ..) => { ..self, model: Some((endpoint, model)), }
  }
}

///|
/// Where the session stands with its counterpart.
pub fn View::presence(self : View) -> Presence {
  self.presence
}

///|
/// Whether the session blocks envelopes from its counterpart.
pub fn View::blocked(self : View) -> Bool {
  self.blocked
}

///|
/// Whether the session asked for the held envelope `id`.
pub fn View::announced(self : View, id : String) -> Bool {
  self.announced.contains(id)
}

///|
/// Read the journal at `path`. A missing file is an empty journal. A torn
/// last line, from a write cut off by a crash, is ignored; any other line
/// that does not decode is an error, so a journal is never misread.
pub async fn read_journal(path : String) -> Array[LifeEvent] {
  let text = @fs.read_text(path) catch {
    _ =>
      if @fs.exists(path) {
        raise JournalUnreadable(path~)
      } else {
        return []
      }
  }
  // The last piece is either empty (the file ends with a newline) or a line
  // whose write was cut off; both are skipped.
  let lines = text.split("\n").map(line => line.to_owned()).to_array()
  let events = []
  for line in lines[:lines.length() - 1] {
    if line.is_blank() {
      continue
    }
    let event : LifeEvent = @json.from_json(@json.parse(line)) catch {
      _ => raise JournalUnreadable(path~)
    }
    events.push(event)
  }
  events
}

///|
/// The life journal exists but could not be read or decoded.
#derive(Debug)
pub(all) suberror JournalUnreadable {
  JournalUnreadable(path~ : String)
}

///|
/// Append one entry. The journal has one writer, the session's engine.
///
/// A write cut off by a crash leaves a torn last line, which `read_journal`
/// skips only while it is last. Before appending, the file is cut back to its
/// last complete line, so the torn bytes never run into the next entry and
/// make the whole journal unreadable.
pub async fn append_journal(path : String, event : LifeEvent) -> Unit {
  let line = ToJson::to_json(event).stringify() + "\n"
  if @fs.exists(path) {
    let text = @fs.read_text(path)
    if !text.is_empty() && !text.has_suffix("\n") {
      let kept = match text.rev_find("\n") {
        Some(index) => text[:index + 1].to_owned()
        None => ""
      }
      @fs.write_text(path, kept + line)
      return
    }
  }
  @fs.write_text(path, line, append=true)
}
