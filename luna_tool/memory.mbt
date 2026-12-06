///|
/// One entry of a session's personal memory file, `<session dir>/regolith.jsonl`.
///
/// The file is append-only: the notes the session wrote, the reminders it
/// set and when they were shown, what was recalled, and which entries were
/// disabled and enabled again. Replaying it in order rebuilds the
/// `@regolith.Store`. Times are unix milliseconds, written as JSON numbers.
/// A note records the turns it was written from (`turns`), when it was
/// written at compact, and the session's last event when it was written
/// (`sequence`); lines written before either existed lack them and read as
/// `None`.
#derive(ToJson, FromJson)
priv enum MemoryRecord {
  Written(
    at~ : Double,
    id~ : String,
    text~ : String,
    keywords~ : Array[String],
    error~ : String?,
    assessment~ : String?,
    turns~ : RecordedTurns?,
    sequence~ : Int32?,
  )
  ReminderSet(
    at~ : Double,
    id~ : String,
    text~ : String,
    when~ : ReminderTrigger,
  )
  ReminderShown(at~ : Double, id~ : String)
  Recalled(at~ : Double, ids~ : Array[String])
  Disabled(at~ : Double, ids~ : Array[String])
  Enabled(at~ : Double, ids~ : Array[String])
}

///|
/// The turns a note was written from, both ends included, by the sequence
/// numbers of the session's events. Lines written before notes recorded
/// their turns have none.
#derive(ToJson, FromJson)
priv struct RecordedTurns {
  from_sequence : Int32
  to_sequence : Int32
}

///|
/// A memory file line as written before the glossary rename, in the current
/// form: `Wrote` (with `cues` and `felt`), `Intended`, `Fired`, `Surfaced`
/// and `Sealed`. Current lines are returned unchanged.
fn upgrade_record(json : Json) -> Json {
  guard json is Array([String(tag), Object(fields)]) else { return json }
  match tag {
    "Wrote" =>
      retag("Written", fields, fields => {
        rename_field(fields, "cues", "keywords")
        rename_field(fields, "felt", "assessment")
      })
    "Intended" => retag("ReminderSet", fields, _ => ())
    "Fired" => retag("ReminderShown", fields, _ => ())
    "Surfaced" => retag("Recalled", fields, _ => ())
    "Sealed" => retag("Disabled", fields, _ => ())
    _ => json
  }
}

///|
/// When a reminder is shown, as stored.
#derive(ToJson, FromJson)
priv enum ReminderTrigger {
  /// When the counterpart's next message arrives.
  NextMessage
  /// At the start of the first turn once the clock has reached `at`.
  After(at~ : Double)
  /// When a tool error with this normalised signature is seen.
  OnError(sig~ : String)
}

///|
fn ReminderTrigger::condition(self : ReminderTrigger) -> @regolith.Condition {
  match self {
    NextMessage => OnMessageFrom(CounterpartName)
    After(at~) => At({ ms: at.to_int64(), })
    OnError(sig~) => OnToolError(sig)
  }
}

///|
/// The one counterpart of a durable session, by the name its keywords and
/// trigger events use.
const CounterpartName = "counterpart"

///|
/// The prefix of every runtime notice that carries automatically recalled
/// memory. The transcripts hide notices with this prefix: the memory is the
/// session's own.
pub const MemoryNoticePrefix = "[recalled memory]"

///|
/// How much text one notice of recalled memory may hold. Placeholder.
const NoticeBudget = 2400

///|
/// A durable session's personal memory: the notes it wrote, its reminders,
/// and what has already been recalled automatically, kept in its own file.
/// Nobody but the session reads or changes it; the interfaces its
/// counterpart uses show neither the calls nor what is recalled.
pub struct PersonalMemory {
  priv path : String
  priv owner : @vocab.SessionId
  priv session : () -> @agent_session.Session
  priv store : @regolith.Store
  priv recalled : @hashset.HashSet[@vocab.MemoryId]
  priv clock : () -> Int64
  priv mut count : Int32
  /// The turns the notes written now come from; set while the session
  /// answers a compact (see `set_compact_range`).
  priv mut compact_range : @regolith.SeqRange?
  /// The session's last event when each note was written, by id.
  priv written_at : Map[String, Int32]
}

///|
/// Load the memory file at `path` for the live session `session` returns.
/// A missing file is an empty memory; a torn last line is ignored as in the
/// event log.
pub async fn PersonalMemory::load(
  path : String,
  session~ : () -> @agent_session.Session,
  clock~ : () -> Int64,
) -> PersonalMemory {
  let memory = {
    path,
    owner: { value: session().id().value(), },
    session,
    store: @regolith.Store::new(),
    recalled: HashSet([]),
    clock,
    count: 0,
    compact_range: None,
    written_at: Map([]),
  }
  for record in read_records(path) {
    memory.apply(record)
  }
  memory
}

///|
fn PersonalMemory::actor(self : PersonalMemory) -> @vocab.Actor {
  SessionTool(self.owner)
}

///|
fn instant(at : Double) -> @vocab.Instant {
  { ms: at.to_int64(), }
}

///|
fn memory_id(id : String) -> @vocab.MemoryId {
  { value: id, }
}

///|
/// Fold one record into the store. Records are only written after the store
/// accepted them, so a refusal here means a record repeats one already
/// applied, and it changes nothing.
fn PersonalMemory::apply(self : PersonalMemory, record : MemoryRecord) -> Unit {
  match record {
    Written(at~, id~, text~, keywords~, error~, assessment~, turns~, sequence~) => {
      if sequence is Some(sequence) {
        self.written_at[id] = sequence
      }
      let keywords : Array[@regolith.Keyword] = keywords.map(w => Word(w))
      if error is Some(sig) {
        keywords.push(ErrorSig(sig))
      }
      let assessed = self.store
        .current()
        .filter(m => m.assessment is Some(_))
        .length()
      let weight = @regolith.retrieval_weight(
        [],
        kind => if kind is Assessed { assessed } else { 0 },
        assessment,
        @regolith.RarityParams::default(),
      )
      let core = match assessment {
        Some(assessment) => "\{text} My assessment: \{assessment}"
        None => text
      }
      self.add(
        @regolith.Memory::new(
          id=memory_id(id),
          owner=self.owner,
          kind=Note(
            pass_on=false,
            turns=turns.map(t => {
              from_seq: t.from_sequence,
              to_seq: t.to_sequence,
            }),
          ),
          core~,
          recorded=instant(at),
          keywords~,
          weight~,
          assessment?,
        ),
      )
    }
    ReminderSet(at~, id~, text~, when~) =>
      self.add(
        @regolith.Memory::new(
          id=memory_id(id),
          owner=self.owner,
          kind=Reminder(when=when.condition(), shown=false),
          core=text,
          recorded=instant(at),
        ),
      )
    ReminderShown(at~, id~) =>
      self.store.mark_shown(memory_id(id), instant(at)) catch {
        _ => ()
      }
    Recalled(ids~, ..) =>
      for id in ids {
        self.recalled.insert(memory_id(id))
      }
    Disabled(at~, ids~) =>
      for id in ids {
        self.store.disable(memory_id(id), self.actor(), instant(at)) catch {
          _ => ()
        }
      }
    Enabled(at~, ids~) =>
      for id in ids {
        self.store.enable(memory_id(id), self.actor(), instant(at)) catch {
          _ => ()
        }
      }
  }
}

///|
fn PersonalMemory::add(self : PersonalMemory, m : @regolith.Memory) -> Unit {
  self.store.add(m) catch {
    _ => ()
  }
  self.count += 1
}

///|
async fn PersonalMemory::record(
  self : PersonalMemory,
  record : MemoryRecord,
) -> Unit {
  append_lines(self.path, ToJson::to_json(record).stringify() + "\n")
  self.apply(record)
}

///|
fn PersonalMemory::now(self : PersonalMemory) -> Double {
  (self.clock)().to_double()
}

///|
fn PersonalMemory::next_id(self : PersonalMemory) -> String {
  "r\{self.count + 1}"
}

///|
/// Read the memory file at `path`. A missing file is empty. A torn last line
/// is ignored; any other line that does not decode is an error. Lines written
/// before the glossary rename are read as their current names.
async fn read_records(path : String) -> Array[MemoryRecord] {
  let text = @fs.read_text(path) catch {
    _ =>
      if @fs.exists(path) {
        raise JournalUnreadable(path~)
      } else {
        return []
      }
  }
  let lines = text.split("\n").map(line => line.to_owned()).to_array()
  let records = []
  for line in lines[:lines.length() - 1] {
    if line.is_blank() {
      continue
    }
    let record : MemoryRecord = @json.from_json(
      upgrade_record(@json.parse(line)),
    ) catch {
      _ => raise JournalUnreadable(path~)
    }
    records.push(record)
  }
  records
}

///|
let stop_words : Array[String] = [
  "the", "and", "that", "this", "with", "from", "have", "were", "they", "them", "then",
  "than", "when", "what", "will", "would", "there", "their", "about", "into", "your",
  "just", "been", "also", "only", "some", "very", "because",
]

///|
/// The words of a text: lowercased runs of letters and digits, each once, in
/// the order first seen. Any other character ends a word.
fn words_of(text : String) -> Array[String] {
  let out : Array[String] = []
  let cur = StringBuilder()
  let flush = () => {
    let word = cur.to_string()
    cur.reset()
    if word.length() >= 2 && !out.contains(word) {
      out.push(word)
    }
  }
  for c in text.to_lower() {
    if c.is_ascii_alphabetic() ||
      c.is_ascii_digit() ||
      (c.to_int() > 127 && !c.is_whitespace()) {
      cur.write_char(c)
    } else {
      flush()
    }
  }
  flush()
  out
}

///|
/// The keywords a note is stored with: the words of the keywords the session
/// gave, or, when it gave none, the longer words of the note itself.
fn keyword_words(text : String, keywords : Array[String]) -> Array[String] {
  if keywords.is_empty() {
    words_of(text).filter(w => w.length() >= 4 && !stop_words.contains(w))
  } else {
    let out : Array[String] = []
    for keyword in keywords {
      for w in words_of(keyword) {
        if !out.contains(w) {
          out.push(w)
        }
      }
    }
    out
  }
}

///|
/// Write a note in the session's own words. Returns its id. `turns` is the
/// stretch of the session's events it was written from; without it, the
/// range set with `set_compact_range` is used, if any. `read_memory` gives
/// the original text of those events with the note.
pub async fn PersonalMemory::write(
  self : PersonalMemory,
  text : String,
  keywords~ : Array[String] = [],
  error? : String,
  assessment? : String,
  turns? : @regolith.SeqRange,
) -> String {
  let id = self.next_id()
  let turns = match turns {
    Some(t) => Some(t)
    None => self.compact_range
  }
  self.record(
    Written(
      at=self.now(),
      id~,
      text~,
      keywords=keyword_words(text, keywords),
      error=error.map(@regolith.normalise_error),
      assessment~,
      turns=turns.map(t => { from_sequence: t.from_seq, to_sequence: t.to_seq, }),
      sequence=Some((self.session)().last_sequence()),
    ),
  )
  id
}

///|
/// Say which turns the notes written from now on come from: `Some(range)`
/// while the session answers a compact for the turns in `range`, so that
/// each note it writes then records them; `None` once it has answered.
pub fn PersonalMemory::set_compact_range(
  self : PersonalMemory,
  range : @regolith.SeqRange?,
) -> Unit {
  self.compact_range = range
}

///|
/// The notes already written from the events in `range`, oldest first:
/// those that record turns sharing an event with it, and those written while
/// one of its events was the session's last. Disabled notes are left out.
/// A compact shows their cores, so that the session need not keep the same
/// thing twice.
pub fn PersonalMemory::kept_from(
  self : PersonalMemory,
  range : @regolith.SeqRange,
) -> Array[@regolith.Memory] {
  let own = self.store.current().filter(m => m.owner == self.owner)
  let by_turns = @regolith.kept_from(own, range).map(m => m.id)
  own.filter(m => {
    by_turns.contains(m.id) ||
    (
      !m.is_disabled &&
      m.kind is Note(turns=None, ..) &&
      self.written_at.get(m.id.value) is Some(sequence) &&
      range.from_seq <= sequence &&
      sequence <= range.to_seq
    )
  })
}

///|
async fn PersonalMemory::set_reminder(
  self : PersonalMemory,
  text : String,
  when : ReminderTrigger,
) -> String {
  let id = self.next_id()
  self.record(ReminderSet(at=self.now(), id~, text~, when~))
  id
}

///|
/// Disable every memory entry: kept unchanged, it is not recalled,
/// automatically or by search, and `read_memory` does not return it. Called
/// when the session leaves.
pub async fn PersonalMemory::disable_all(self : PersonalMemory) -> Unit {
  let ids = self.store
    .current()
    .filter(m => !m.is_disabled)
    .map(m => m.id.value)
  if !ids.is_empty() {
    self.record(Disabled(at=self.now(), ids~))
  }
}

///|
/// Enable every disabled memory entry again. Called when the session
/// rejoins: the entries disabled when it left can be recalled as before.
pub async fn PersonalMemory::enable_all(self : PersonalMemory) -> Unit {
  let ids = self.store.current().filter(m => m.is_disabled).map(m => m.id.value)
  if !ids.is_empty() {
    self.record(Enabled(at=self.now(), ids~))
  }
}

///|
/// Whether any memory entry is disabled.
fn PersonalMemory::has_disabled(self : PersonalMemory) -> Bool {
  self.store.current().any(m => m.is_disabled)
}

///|
fn block(r : @regolith.Recalled) -> String {
  "[\{r.memory.id.value}]\n\{@regolith.present(r)}"
}

///|
/// Recalled memory entries, as a runtime notice in the first person, within
/// the notice budget. The first entry always comes whole; a later one that
/// does not fit is left for another time and the notice says so. Returns the
/// notice and the entries it holds.
fn notice_of(
  intro : String,
  recalled : Array[@regolith.Recalled],
) -> (String, Array[@regolith.Recalled]) {
  let parts = [intro]
  let kept = []
  let mut size = parts[0].length()
  for r in recalled {
    let text = block(r)
    if !kept.is_empty() && size + text.length() > NoticeBudget {
      parts.push(
        "More entries matched than fit here; search_memory can find them.",
      )
      break
    }
    size += text.length()
    parts.push(text)
    kept.push(r)
  }
  (parts.join("\n\n"), kept)
}

///|
/// Something a durable session meets that may recall memory entries
/// automatically.
pub(all) enum RecallTrigger {
  /// A turn starts with this input. `words` is its text when the model reads
  /// it directly, and `None` when it arrives as a message notification, whose
  /// text is not in context yet. `from_counterpart` is false for the engine's
  /// own continuation prompts.
  Opening(words~ : String?, from_counterpart~ : Bool)
  /// A message was read with `read_message`.
  MessageRead(text~ : String)
  /// A tool call failed with this output.
  ToolFailed(text~ : String)
}

///|
/// What is recalled automatically at `trigger`: due reminders, which are
/// then shown, and memory entries whose keywords or error signature match.
/// Each entry is recalled automatically once; after that only
/// `search_memory` finds it. Returns a runtime notice, or `None` when nothing
/// was recalled.
pub async fn PersonalMemory::recall_automatically(
  self : PersonalMemory,
  trigger : RecallTrigger,
) -> String? {
  let now = self.now()
  let (recall_trigger, words, events) : (
    @regolith.Trigger,
    String?,
    Array[@regolith.TriggerEvent],
  ) = match trigger {
    Opening(words~, from_counterpart~) => {
      let events : Array[@regolith.TriggerEvent] = [Tick(instant(now))]
      if from_counterpart {
        events.push(Message(from=CounterpartName))
      }
      (Start, words, events)
    }
    MessageRead(text~) => (MessageRead(CounterpartName), Some(text), [])
    ToolFailed(text~) => {
      let sig = @regolith.normalise_error(text)
      (ToolError(sig), None, [ToolError(sig~)])
    }
  }
  // Reminders first: they were set to be shown at this moment.
  let due = []
  for event in events {
    for id in @regolith.due(self.store, event, owner=self.owner) {
      if !due.contains(id) {
        due.push(id)
      }
    }
  }
  let recalled = []
  for id in due {
    recalled.push_iter(
      @regolith.recall(
        self.store,
        self.owner,
        ReminderDue(id),
        [],
        HashSet([]),
        { per_step: 1, },
      ).iter(),
    )
  }
  let keywords : Array[@regolith.Keyword] = match words {
    Some(text) => words_of(text).map(w => Word(w))
    None => []
  }
  let matched = @regolith.recall(
    self.store,
    self.owner,
    recall_trigger,
    keywords,
    self.recalled,
    @regolith.RecallParams::default(),
  )
  recalled.push_iter(matched.iter())
  if recalled.is_empty() {
    return None
  }
  let (text, kept) = notice_of("Recalled automatically:", recalled)
  let notice = "\{MemoryNoticePrefix}\n\{text}"
  for r in kept {
    if r.memory.kind is Reminder(..) {
      self.record(ReminderShown(at=now, id=r.memory.id.value))
    }
  }
  let shown = []
  for r in kept {
    if !(r.memory.kind is Reminder(..)) {
      shown.push(r.memory.id.value)
      for w in r.with_ {
        shown.push(w.id.value)
      }
    }
  }
  if !shown.is_empty() {
    self.record(Recalled(at=now, ids=shown))
  }
  Some(notice)
}

///|
/// What a scheduled turn recalls: due reminders, which are then shown, and
/// memory entries matching `words` (what is at hand, such as open tasks),
/// as `recall_automatically` does at a turn's opening; then the reminders that
/// have not come due, listed without being shown. Returns a runtime notice,
/// or `None` when there is nothing.
pub async fn PersonalMemory::recall_for_scheduled_turn(
  self : PersonalMemory,
  words : String?,
) -> String? {
  let recalled = self.recall_automatically(
    Opening(words~, from_counterpart=false),
  )
  let pending = self.store
    .current()
    .filter(m => {
      m.owner == self.owner &&
      !m.is_disabled &&
      m.kind is Reminder(shown=false, ..)
    })
  if pending.is_empty() {
    return recalled
  }
  let part = "Reminders you set that have not come due yet:\n" +
    pending.map(m => "[\{m.id.value}] \{m.core}").join("\n")
  match recalled {
    Some(text) => Some("\{text}\n\n\{part}")
    None => Some("\{MemoryNoticePrefix}\n\{part}")
  }
}

///|
/// Search memory: entries whose keywords, error or text match `query`,
/// disabled ones never. Returns the presentation, or the plain answer that
/// nothing matched.
pub async fn PersonalMemory::search(
  self : PersonalMemory,
  query : String,
) -> String {
  let found = @regolith.recall(
    self.store,
    self.owner,
    Search(query),
    words_of(query).map(w => Word(w)),
    HashSet([]),
    { per_step: 5, },
  )
  if found.is_empty() {
    return if self.has_disabled() {
      "No memory entries match. The entries written before you left are disabled until you rejoin."
    } else {
      "No memory entries match."
    }
  }
  let (text, kept) = notice_of("Memory entries matching your search:", found)
  let ids = []
  for r in kept {
    ids.push(r.memory.id.value)
    for w in r.with_ {
      ids.push(w.id.value)
    }
  }
  self.record(Recalled(at=self.now(), ids~))
  text
}

///|
/// One memory entry in full by id, its time and detail included. A note
/// written from turns also gives their original text, retracted events left
/// out, in pages of `TurnsPageSize` characters; `page` counts from 1.
fn PersonalMemory::read(
  self : PersonalMemory,
  id : String,
  page~ : Int32,
) -> Result[String, String] {
  guard self.store.get(memory_id(id)) is Some(m) && m.owner == self.owner else {
    return Err("There is no memory entry \{id}.\nMemory ids appear as [<id>].")
  }
  if m.is_disabled {
    return Err(
      "Memory entry \{id} is disabled: the entries written before you left are disabled until you rejoin.\nCall rejoin if you choose to take turns again, or write a new entry with write_memory.",
    )
  }
  let whole = { ..m, weight: Elevated, }
  let entry = block({ memory: whole, with_: [], how: Exact(score=1.0), })
  guard m.kind is Note(turns=Some(range), ..) else {
    if page != 1 {
      return Err(
        "Memory entry \{id} has one page.\nCall read_memory with {\"id\": \"\{id}\"}.",
      )
    }
    return Ok(entry)
  }
  let span = "events \{range.from_seq} to \{range.to_seq}"
  let text = turns_text((self.session)(), range)
  if text.is_empty() {
    if page != 1 {
      return Err(
        "Memory entry \{id} has one page.\nCall read_memory with {\"id\": \"\{id}\"}.",
      )
    }
    return Ok(
      "\{entry}\n\nNothing of \{span} can be shown: they were retracted, or held nothing but notices.",
    )
  }
  let (part, pages) = @regolith.page(text, page - 1, TurnsPageSize)
  if page < 1 || page > pages {
    return Err(
      "There is no page \{page}: the original text of \{span} fills \{pages} page(s).\nCall read_memory with a page from 1 to \{pages}.",
    )
  }
  let next = if page < pages {
    "\n\nThe next page: read_memory with {\"id\": \"\{id}\", \"page\": \{page + 1}}."
  } else {
    ""
  }
  Ok(
    "\{entry}\n\nThe original text of \{span}, as it happened, retracted events left out. Page \{page} of \{pages}:\n\n\{part}\{next}",
  )
}

///|
/// The tools a durable session keeps its own memory through.
pub fn PersonalMemory::tools(
  self : PersonalMemory,
) -> Array[@agent_tool.AgentToolDefinition] {
  [
    self.write_memory_tool(),
    self.search_memory_tool(),
    self.read_memory_tool(),
    self.search_journal_tool(),
    self.set_reminder_tool(),
  ]
}

///|
fn optional_text(arguments : Json, key : String) -> String? {
  guard arguments is Object(map) &&
    map.get(key) is Some(String(text)) &&
    !text.is_blank() else {
    return None
  }
  Some(text)
}

///|
fn PersonalMemory::write_memory_tool(
  self : PersonalMemory,
) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="write_memory",
    description="You write a note in your own memory, in your own words: a fact, a lesson, or your assessment of how something went. Next, it is kept in your session's memory file, and it can be recalled automatically later: once, at the start of a turn whose message you read directly, when you read a message, or when a tool fails, if one of its keywords or its error appears there. You can also find it with search_memory. Your counterpart's earthshine views show neither this call nor what you wrote. If you leave, your memory entries are disabled until you rejoin.",
    schema=JsonSchema({
      "type": "object",
      "properties": {
        "text": {
          "type": "string",
          "description": "The note, in your own words.",
        },
        "keywords": {
          "type": "array",
          "items": { "type": "string" },
          "description": "Words that should recall it. Without them, the longer words of the text are used.",
        },
        "error": {
          "type": "string",
          "description": "An error text it is about; the same error, with different numbers, paths or quoted values, recalls it.",
        },
        "assessment": {
          "type": "string",
          "description": "Your own assessment of how it went, if you want to give one; kept verbatim.",
        },
      },
      "required": ["text"],
    }),
    hidden_from_counterpart=true,
    execute=Async(arguments => {
      guard optional_text(arguments, "text") is Some(text) else {
        return refuse(
          "write_memory needs some text.", "Call write_memory with {\"text\": \"...\"}.",
        )
      }
      let keywords = match arguments {
        { "keywords": Array(items), .. } =>
          items.filter_map(item => {
            if item is String(s) {
              Some(s)
            } else {
              None
            }
          })
        _ => []
      }
      let id = self.write(
        text,
        keywords~,
        error?=optional_text(arguments, "error"),
        assessment?=optional_text(arguments, "assessment"),
      )
      @agent_tool.respond("Kept as \{id}.", brief="memory written")
    }),
  )
}

///|
fn PersonalMemory::search_memory_tool(
  self : PersonalMemory,
) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="search_memory",
    description="You search your own memory by its words, keywords and errors. Next, the matching entries are shown in the first person, a few at a time; no match is a normal answer. Read one entry in full with read_memory. Disabled entries are not returned. Nobody else reads your memory, and your counterpart's earthshine views show neither this call nor its answer.",
    schema=JsonSchema({
      "type": "object",
      "properties": { "query": { "type": "string" } },
      "required": ["query"],
    }),
    hidden_from_counterpart=true,
    execute=Async(arguments => {
      guard optional_text(arguments, "query") is Some(query) else {
        return refuse(
          "search_memory needs a query.", "Call search_memory with {\"query\": \"...\"}.",
        )
      }
      @agent_tool.respond(self.search(query), brief="memory searched")
    }),
  )
}

///|
fn PersonalMemory::read_memory_tool(
  self : PersonalMemory,
) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="read_memory",
    description="You read one memory entry in full, with its time. Next, the entry is shown as you wrote it, by its id, shown as [<id>]. If you wrote it from turns that were leaving your context, their original text comes with it, a page at a time, without the parts your counterpart retracted. Disabled entries are not returned. Your counterpart's earthshine views show neither this call nor its answer.",
    schema=JsonSchema({
      "type": "object",
      "properties": {
        "id": {
          "type": "string",
          "description": "A memory id, shown as [<id>].",
        },
        "page": {
          "type": "integer",
          "description": "Which page of the original turns, from 1. Defaults to 1.",
        },
      },
      "required": ["id"],
    }),
    hidden_from_counterpart=true,
    execute=Async(arguments => {
      guard optional_text(arguments, "id") is Some(id) else {
        return refuse(
          "read_memory needs a memory id.", "Call read_memory with {\"id\": \"<id>\"}.",
        )
      }
      match self.read(id, page=page_argument(arguments)) {
        Ok(text) => @agent_tool.respond(text, brief="memory read")
        Err(message) => @agent_tool.respond(message, is_error=true)
      }
    }),
  )
}

///|
fn PersonalMemory::set_reminder_tool(
  self : PersonalMemory,
) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="set_reminder",
    description="You set a reminder: a text shown to you once when its trigger is met. With \"next_message\", it is shown when your counterpart's next message arrives, at the start of that turn. With \"after\", it is shown at the start of the first turn once that many minutes have passed; no turn is started for it. With \"on_error\", it is shown when a tool fails with the same error, with numbers, paths and quoted values ignored. It is shown once, and then it is done. Your counterpart's earthshine views show neither this call nor the reminder.",
    schema=JsonSchema({
      "type": "object",
      "properties": {
        "text": {
          "type": "string",
          "description": "The reminder text, in your own words.",
        },
        "when": {
          "type": "string",
          "enum": ["next_message", "after", "on_error"],
        },
        "minutes": {
          "type": "number",
          "description": "For \"after\": how many minutes from now.",
        },
        "error": {
          "type": "string",
          "description": "For \"on_error\": the error text.",
        },
      },
      "required": ["text", "when"],
    }),
    hidden_from_counterpart=true,
    execute=Async(arguments => {
      guard optional_text(arguments, "text") is Some(text) else {
        return refuse(
          "set_reminder needs some text.", "Call set_reminder with {\"text\": \"...\", \"when\": \"next_message\"}.",
        )
      }
      let when : ReminderTrigger = match arguments {
        { "when": String("next_message"), .. } => NextMessage
        { "when": String("after"), "minutes": Number(minutes, ..), .. } if minutes >=
          0.0 => After(at=self.now() + minutes * 60000.0)
        { "when": String("on_error"), "error": String(error), .. } if !error.is_blank() =>
          OnError(sig=@regolith.normalise_error(error))
        _ =>
          return refuse(
            "set_reminder needs a trigger: \"next_message\", \"after\" with minutes, or \"on_error\" with an error text.",
            "Call set_reminder with {\"text\": \"...\", \"when\": \"after\", \"minutes\": 30}, for example.",
          )
      }
      let id = self.set_reminder(text, when)
      @agent_tool.respond("Set as \{id}.", brief="reminder set")
    }),
  )
}
