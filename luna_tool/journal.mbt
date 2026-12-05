///|
/// One entry of a session's event log, `<session dir>/luna.jsonl`.
///
/// The event log records what a session did about its counterpart and its
/// messages: leaving and rejoining, muting, listing muted messages, and its
/// work log. Only the session's own tool calls and its engine write it. Times
/// are unix milliseconds, written as JSON numbers.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum LunaEvent {
  /// The session left. When `resumable`, a new message from its counterpart
  /// is shown to it and it may rejoin.
  Left(at~ : Double, resumable~ : Bool, final_message~ : String?)
  Rejoined(at~ : Double)
  Muted(at~ : Double)
  Unmuted(at~ : Double)
  /// The session listed the messages that arrived while it was muted.
  MutedListed(at~ : Double, ids~ : Array[String])
  /// A work log entry.
  Logged(at~ : Double, text~ : String)
  /// The session sent a message with `send`. `to` is its recipient (only
  /// `"counterpart"` exists yet), `chars` the length of the text, and `file`
  /// where a text too long to travel inline was written whole. The words
  /// themselves are in the session log, in the call the person sees.
  MessageSent(at~ : Double, to~ : String, chars~ : Int32, file~ : String?)
  /// The current charter, whose fingerprint is `digest`, was sent to a
  /// session whose stored prompt did not hold it (see `Luna::begin_turn`).
  CharterDelivered(at~ : Double, digest~ : String)
  /// The session ended a turn without replying (`end_turn`). Recorded so that
  /// a turn with no reply is not mistaken for a failure.
  EndedTurn(at~ : Double)
  /// The environment ended a turn (see `suspend.mbt`): the session is
  /// suspended, not failed, until its next turn resumes it.
  Suspended(at~ : Double, reason~ : @vocab.SuspendReason)
  /// The next turn resumed the session.
  Resumed(at~ : Double)
  /// A turn started on `model` at `endpoint`, which differs from the last
  /// model recorded (or none was).
  ModelUsed(at~ : Double, endpoint~ : String, model~ : String)
  /// The person gave the session scheduled turns (see `scheduled_turn.mbt`).
  ScheduledTurnsOffered(at~ : Double)
  /// The person took them back.
  ScheduledTurnsWithdrawn(at~ : Double)
  /// The session answered: a scheduled turn about every `every_ms`
  /// milliseconds, or none when `every_ms` is `null`.
  ScheduleSet(at~ : Double, every_ms~ : Double?)
  /// A scheduled turn started; `offer` marks the one offer turn of an offer.
  ScheduledTurnStarted(at~ : Double, offer~ : Bool)
  /// It ended. `interrupted` when a person's message, or the engine
  /// stopping, cut it short rather than the session ending it.
  ScheduledTurnEnded(at~ : Double, interrupted~ : Bool)
}

///|
/// The event log folded: whether the session left and if so whether it is
/// resumable, whether it muted its counterpart, which muted messages it
/// listed, how many work log entries it wrote and messages it sent, since
/// when and why it is suspended, the model its last turn ran on
/// (`(endpoint, model)`), and its scheduled turns: whether they are given and
/// answered, when they started, whether one is running, and how many
/// messages the running one sent.
#derive(Debug)
pub struct StatusView {
  /// `Some(resumable)` once the session left, `None` while it takes turns.
  left : Bool?
  muted : Bool
  muted_listed : Array[String]
  log_entries : Int32
  messages_sent : Int32
  suspended : (Double, @vocab.SuspendReason)?
  model : (String, String)?
  /// The fingerprint of the last charter sent to the session, if any.
  charter_delivered : String?
  scheduled_turns : @session.ScheduledTurns
  scheduled_starts : Array[Double]
  scheduled_running : Bool
  /// Messages sent since the last scheduled turn started, while it ran.
  sent_in_scheduled_turn : Int32
}

///|
/// The view of an empty event log: taking turns, not muted, no log entries.
pub fn StatusView::new() -> StatusView {
  {
    left: None,
    muted: false,
    muted_listed: [],
    log_entries: 0,
    messages_sent: 0,
    suspended: None,
    model: None,
    charter_delivered: None,
    scheduled_turns: Off(asked_before=false),
    scheduled_starts: [],
    scheduled_running: false,
    sent_in_scheduled_turn: 0,
  }
}

///|
/// Apply one event log entry.
pub fn StatusView::apply(self : StatusView, event : LunaEvent) -> StatusView {
  match event {
    Left(resumable~, ..) => { ..self, left: Some(resumable), }
    Rejoined(_) => { ..self, left: None, }
    Muted(_) => { ..self, muted: true, }
    Unmuted(_) => { ..self, muted: false, }
    MutedListed(ids~, ..) =>
      { ..self, muted_listed: [..self.muted_listed, ..ids], }
    Logged(_) => { ..self, log_entries: self.log_entries + 1, }
    MessageSent(_) =>
      {
        ..self,
        messages_sent: self.messages_sent + 1,
        sent_in_scheduled_turn: self.sent_in_scheduled_turn +
        (if self.scheduled_running { 1 } else { 0 }),
      }
    EndedTurn(_) => self
    CharterDelivered(digest~, ..) =>
      { ..self, charter_delivered: Some(digest), }
    Suspended(at~, reason~) => { ..self, suspended: Some((at, reason)), }
    Resumed(_) => { ..self, suspended: None, }
    ModelUsed(endpoint~, model~, ..) =>
      { ..self, model: Some((endpoint, model)), }
    // An entry the record would refuse changes nothing: the event log is
    // read, never rejected.
    ScheduledTurnsOffered(_) =>
      {
        ..self,
        scheduled_turns: self.scheduled_turns
        .give()
        .unwrap_or(self.scheduled_turns),
      }
    ScheduledTurnsWithdrawn(_) =>
      {
        ..self,
        scheduled_turns: self.scheduled_turns
        .withdraw()
        .unwrap_or(self.scheduled_turns),
      }
    ScheduleSet(every_ms~, ..) => {
      let schedule : @session.Schedule = match every_ms {
        Some(ms) => Every({ ms: ms.to_int64(), })
        None => Declined
      }
      {
        ..self,
        scheduled_turns: self.scheduled_turns
        .answer(schedule)
        .unwrap_or(self.scheduled_turns),
      }
    }
    ScheduledTurnStarted(at~, ..) =>
      {
        ..self,
        scheduled_turns: self.scheduled_turns
        .start({ ms: at.to_int64(), })
        .unwrap_or(self.scheduled_turns),
        scheduled_starts: [..self.scheduled_starts, at],
        scheduled_running: true,
        sent_in_scheduled_turn: 0,
      }
    ScheduledTurnEnded(at~, interrupted~) =>
      {
        ..self,
        scheduled_turns: self.scheduled_turns.end_turn(
          { ms: at.to_int64(), },
          interrupted~,
        ),
        scheduled_running: false,
      }
  }
}

///|
/// Whether the session left its counterpart.
pub fn StatusView::has_left(self : StatusView) -> Bool {
  self.left is Some(_)
}

///|
/// Whether the session mutes its counterpart.
pub fn StatusView::muted(self : StatusView) -> Bool {
  self.muted
}

///|
/// Whether the session listed the muted message `id`.
pub fn StatusView::listed(self : StatusView, id : String) -> Bool {
  self.muted_listed.contains(id)
}

///|
/// Read the event log at `path`. A missing file is an empty log. A torn last
/// line, from a write cut off by a crash, is ignored; any other line that
/// does not decode is an error, so a log is never misread. Lines written
/// before the glossary rename are read as their current names (see
/// `upgrade_event`).
pub async fn read_journal(path : String) -> Array[LunaEvent] {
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
    let event : LunaEvent = @json.from_json(upgrade_event(@json.parse(line))) catch {
      _ => raise JournalUnreadable(path~)
    }
    events.push(event)
  }
  events
}

///|
/// `[tag, fields]` with `tag` renamed and `fields` rewritten by `f`.
fn retag(
  tag : String,
  fields : Map[String, Json],
  f : (Map[String, Json]) -> Unit,
) -> Json {
  let copy : Map[String, Json] = Map([])
  for key, value in fields {
    copy[key] = value
  }
  f(copy)
  [Json::string(tag), Json::object(copy)]
}

///|
/// Rename `old` to `new` in `fields`, if present.
fn rename_field(fields : Map[String, Json], old : String, new : String) -> Unit {
  if fields.get(old) is Some(value) {
    fields.remove(old)
    fields[new] = value
  }
}

///|
/// An event log line as written before the glossary rename, in the current
/// form: `Left` with a `door` (`"Ajar"` or `"Closed"`) and `words`,
/// `CameBack`, `Blocked`, `Unblocked`, `Announced`, `Noted`, `Slept` with a
/// `cause`, `Woke` and `RanOn`. Current lines are returned unchanged.
fn upgrade_event(json : Json) -> Json {
  guard json is Array([String(tag), Object(fields)]) else { return json }
  match tag {
    "Left" if fields.contains("door") =>
      retag("Left", fields, fields => {
        let resumable = match fields.get("door") {
          Some(String("Ajar")) | Some(Array([String("Ajar")])) => true
          _ => false
        }
        fields.remove("door")
        fields["resumable"] = Json::boolean(resumable)
        rename_field(fields, "words", "final_message")
      })
    "CameBack" => retag("Rejoined", fields, _ => ())
    "Blocked" => retag("Muted", fields, _ => ())
    "Unblocked" => retag("Unmuted", fields, _ => ())
    "Announced" => retag("MutedListed", fields, _ => ())
    "Noted" => retag("Logged", fields, _ => ())
    "Slept" =>
      retag("Suspended", fields, fields => {
        if fields.get("cause") is Some(cause) {
          fields.remove("cause")
          fields["reason"] = upgrade_reason(cause)
        }
      })
    "Woke" => retag("Resumed", fields, _ => ())
    "RanOn" => retag("ModelUsed", fields, _ => ())
    _ => json
  }
}

///|
/// A suspend reason as written before the rename (`EnvironmentFailure`,
/// `BalanceExhausted`, `Contention`, `StepBudget`, `PersonPut`), in the
/// current form. The fields kept their names.
fn upgrade_reason(json : Json) -> Json {
  match json {
    String("Contention") => Json::string("InsufficientResources")
    Array([String(tag), Object(fields)]) => {
      let renamed = match tag {
        "EnvironmentFailure" => "ProviderError"
        "BalanceExhausted" => "InsufficientBalance"
        "StepBudget" => "StepLimitReached"
        "PersonPut" => "ManualSuspend"
        other => other
      }
      retag(renamed, fields, _ => ())
    }
    _ => json
  }
}

///|
/// The event log exists but could not be read or decoded.
#derive(Debug)
pub(all) suberror JournalUnreadable {
  JournalUnreadable(path~ : String)
}

///|
/// Append one entry. The event log has one writer, the session's engine.
pub async fn append_journal(path : String, event : LunaEvent) -> Unit {
  append_lines(path, ToJson::to_json(event).stringify() + "\n")
}

///|
/// Append complete lines (`text` ends with a newline) to one of the session's
/// JSON-lines files: the event log, memory or the task log.
///
/// The session directory may not exist yet: a new session's first turn
/// writes here before its first log entry creates it. And a write cut off by
/// a crash leaves a torn last line, which the readers skip only while it is
/// last, so the file is first cut back to its last complete line; otherwise
/// the torn bytes would run into the next entry and make the file unreadable.
async fn append_lines(path : String, text : String) -> Unit {
  if @fs.exists(path) {
    let current = @fs.read_text(path)
    if !current.is_empty() && !current.has_suffix("\n") {
      let kept = match current.rev_find("\n") {
        Some(index) => current[:index + 1].to_owned()
        None => ""
      }
      @fs.write_text(path, kept + text)
      return
    }
  } else if path.rev_find("/") is Some(index) && index > 0 {
    @fs.mkdir(path[:index], recursive=true, allow_existing=true)
  }
  @fs.write_text(path, text, append=true)
}
