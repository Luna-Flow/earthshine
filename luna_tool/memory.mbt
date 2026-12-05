///|
/// One entry of a session's personal memory file, `<session dir>/regolith.jsonl`.
///
/// The file is append-only: what the session wrote down, the intentions it
/// set and when they fired, what came to mind on its own, and what was
/// sealed. Replaying it in order rebuilds the `@regolith.Store`. Times are
/// unix milliseconds, written as JSON numbers.
#derive(ToJson, FromJson)
priv enum MemoryRecord {
  Wrote(
    at~ : Double,
    id~ : String,
    text~ : String,
    cues~ : Array[String],
    error~ : String?,
    felt~ : String?,
  )
  Intended(at~ : Double, id~ : String, text~ : String, when~ : Reminder)
  Fired(at~ : Double, id~ : String)
  Surfaced(at~ : Double, ids~ : Array[String])
  Sealed(at~ : Double, ids~ : Array[String])
}

///|
/// When an intention comes to mind, as stored.
#derive(ToJson, FromJson)
priv enum Reminder {
  /// When the counterpart's next message arrives.
  NextMessage
  /// At the start of the first turn once the clock has reached `at`.
  After(at~ : Double)
  /// When a tool error with this normalised signature is seen.
  OnError(sig~ : String)
}

///|
fn Reminder::condition(self : Reminder) -> @regolith.Condition {
  match self {
    NextMessage => OnMessageFrom(CounterpartName)
    After(at~) => At({ ms: at.to_int64(), })
    OnError(sig~) => OnToolError(sig)
  }
}

///|
/// The one counterpart of a durable session, by the name its features and
/// happenings use.
const CounterpartName = "counterpart"

///|
/// The prefix of every runtime notice that carries what came to mind. The
/// transcripts hide notices with this prefix: the memory is the session's
/// own.
pub const MemoryNoticePrefix = "[memory]"

///|
/// How much text one notice of what came to mind may hold. Placeholder.
const NoticeBudget = 2400

///|
/// A durable session's personal memory: what it wrote down, its intentions,
/// and what has already come to mind, kept in its own file. Nobody but the
/// session reads or changes it; the interfaces its counterpart uses show
/// neither the calls nor what comes to mind.
pub struct PersonalMemory {
  priv path : String
  priv owner : @vocab.SessionId
  priv store : @regolith.Store
  priv surfaced : @hashset.HashSet[@vocab.MemoryId]
  priv clock : () -> Int64
  priv mut count : Int32
}

///|
/// Load the memory file at `path` for the session `owner`. A missing file is
/// an empty memory; a torn last line is ignored as in the life journal.
pub async fn PersonalMemory::load(
  path : String,
  owner~ : String,
  clock~ : () -> Int64,
) -> PersonalMemory {
  let memory = {
    path,
    owner: { value: owner, },
    store: @regolith.Store::new(),
    surfaced: HashSet([]),
    clock,
    count: 0,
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
    Wrote(at~, id~, text~, cues~, error~, felt~) => {
      let features : Array[@regolith.Feature] = cues.map(w => Word(w))
      if error is Some(sig) {
        features.push(ErrorSig(sig))
      }
      let spoke = self.store
        .current()
        .filter(m => m.own_words is Some(_))
        .length()
      let depth = @regolith.depth(
        [],
        kind => if kind is Spoke { spoke } else { 0 },
        felt,
        @regolith.RarityParams::default(),
      )
      let core = match felt {
        Some(felt) => "\{text} How it was for me: \{felt}"
        None => text
      }
      self.add(
        @regolith.Memory::new(
          id=memory_id(id),
          owner=self.owner,
          kind=Note(pass_on=false),
          core~,
          recorded=instant(at),
          features~,
          depth~,
          own_words?=felt,
        ),
      )
    }
    Intended(at~, id~, text~, when~) =>
      self.add(
        @regolith.Memory::new(
          id=memory_id(id),
          owner=self.owner,
          kind=Intention(when=when.condition(), fired=false),
          core=text,
          recorded=instant(at),
        ),
      )
    Fired(at~, id~) =>
      self.store.fire(memory_id(id), instant(at)) catch {
        _ => ()
      }
    Surfaced(ids~, ..) =>
      for id in ids {
        self.surfaced.insert(memory_id(id))
      }
    Sealed(at~, ids~) =>
      for id in ids {
        self.store.seal(memory_id(id), self.actor(), instant(at)) catch {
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
  @fs.write_text(
    self.path,
    ToJson::to_json(record).stringify() + "\n",
    append=true,
  )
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
/// is ignored; any other line that does not decode is an error.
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
    let record : MemoryRecord = @json.from_json(@json.parse(line)) catch {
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
/// The cue words a note is stored with: the words of the cues the session
/// gave, or, when it gave none, the longer words of the note itself.
fn cue_words(text : String, cues : Array[String]) -> Array[String] {
  if cues.is_empty() {
    words_of(text).filter(w => w.length() >= 4 && !stop_words.contains(w))
  } else {
    let out : Array[String] = []
    for cue in cues {
      for w in words_of(cue) {
        if !out.contains(w) {
          out.push(w)
        }
      }
    }
    out
  }
}

///|
/// Write something down in the session's own words. Returns its id.
pub async fn PersonalMemory::remember(
  self : PersonalMemory,
  text : String,
  cues~ : Array[String] = [],
  error? : String,
  felt? : String,
) -> String {
  let id = self.next_id()
  self.record(
    Wrote(
      at=self.now(),
      id~,
      text~,
      cues=cue_words(text, cues),
      error=error.map(@regolith.normalise_error),
      felt~,
    ),
  )
  id
}

///|
async fn PersonalMemory::intend(
  self : PersonalMemory,
  text : String,
  when : Reminder,
) -> String {
  let id = self.next_id()
  self.record(Intended(at=self.now(), id~, text~, when~))
  id
}

///|
/// Seal every memory: kept unchanged, it never comes to mind again and
/// `recall` does not return it. Called when the session leaves.
pub async fn PersonalMemory::seal_all(self : PersonalMemory) -> Unit {
  let ids = self.store.current().filter(m => !m.is_sealed).map(m => m.id.value)
  if !ids.is_empty() {
    self.record(Sealed(at=self.now(), ids~))
  }
}

///|
/// Whether any memory is sealed.
fn PersonalMemory::has_sealed(self : PersonalMemory) -> Bool {
  self.store.current().any(m => m.is_sealed)
}

///|
fn block(r : @regolith.Recalled) -> String {
  "[\{r.memory.id.value}]\n\{@regolith.present(r)}"
}

///|
/// What came to mind, as a runtime notice in the first person, within the
/// notice budget. The first memory always comes whole; a later one that does
/// not fit is left for another time and the notice says so. Returns the
/// notice and the memories it holds.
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
        "More came to mind than fits here; I can recall it when I choose.",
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
/// A happening a durable session meets, that may bring memories to mind.
pub(all) enum Cue {
  /// A turn starts with this input. `words` is its text when the model reads
  /// it directly, and `None` when it arrives as an envelope, whose text is
  /// not in context yet. `from_counterpart` is false for the engine's own
  /// continuation prompts.
  Opening(words~ : String?, from_counterpart~ : Bool)
  /// An envelope was opened and its text read.
  Opened(text~ : String)
  /// A tool call failed with this output.
  ToolFailed(text~ : String)
}

///|
/// What comes to mind on its own at `cue`: due intentions, which then fire,
/// and memories whose cue words or error signature match. Each memory comes
/// to mind on its own once; after that only `recall` brings it back. Returns
/// a runtime notice, or `None` when nothing came to mind.
pub async fn PersonalMemory::comes_to_mind(
  self : PersonalMemory,
  cue : Cue,
) -> String? {
  let now = self.now()
  let (trigger, words, happenings) : (
    @regolith.Trigger,
    String?,
    Array[@regolith.Happening],
  ) = match cue {
    Opening(words~, from_counterpart~) => {
      let happenings : Array[@regolith.Happening] = [Tick(instant(now))]
      if from_counterpart {
        happenings.push(Message(from=CounterpartName))
      }
      (Start, words, happenings)
    }
    Opened(text~) => (EnvelopeOpened(CounterpartName), Some(text), [])
    ToolFailed(text~) => {
      let sig = @regolith.normalise_error(text)
      (ToolError(sig), None, [ToolError(sig~)])
    }
  }
  // Intentions first: they were set to come to mind at this moment.
  let intended = []
  for happening in happenings {
    for id in @regolith.due(self.store, happening, owner=self.owner) {
      if !intended.contains(id) {
        intended.push(id)
      }
    }
  }
  let recalled = []
  for id in intended {
    recalled.push_iter(
      @regolith.surface(
        self.store,
        self.owner,
        IntentionDue(id),
        [],
        HashSet([]),
        { per_step: 1, },
      ).iter(),
    )
  }
  let cues : Array[@regolith.Feature] = match words {
    Some(text) => words_of(text).map(w => Word(w))
    None => []
  }
  let unbidden = @regolith.surface(
    self.store,
    self.owner,
    trigger,
    cues,
    self.surfaced,
    @regolith.SurfaceParams::default(),
  )
  recalled.push_iter(unbidden.iter())
  if recalled.is_empty() {
    return None
  }
  let (text, kept) = notice_of("This comes to mind:", recalled)
  let notice = "\{MemoryNoticePrefix}\n\{text}"
  for r in kept {
    if r.memory.kind is Intention(..) {
      self.record(Fired(at=now, id=r.memory.id.value))
    }
  }
  let shown = []
  for r in kept {
    if !(r.memory.kind is Intention(..)) {
      shown.push(r.memory.id.value)
      for w in r.with_ {
        shown.push(w.id.value)
      }
    }
  }
  if !shown.is_empty() {
    self.record(Surfaced(at=now, ids=shown))
  }
  Some(notice)
}

///|
/// Try to remember on purpose: memories whose cue words, error or text match
/// `query`, sealed ones never. Returns the presentation, or the plain answer
/// that nothing came to mind.
pub async fn PersonalMemory::recall(
  self : PersonalMemory,
  query : String,
) -> String {
  let found = @regolith.surface(
    self.store,
    self.owner,
    Remember(query),
    words_of(query).map(w => Word(w)),
    HashSet([]),
    { per_step: 5, },
  )
  if found.is_empty() {
    return if self.has_sealed() {
      "Nothing comes to mind. What you remembered before you left is sealed and does not come back."
    } else {
      "Nothing comes to mind."
    }
  }
  let (text, kept) = notice_of("This comes back to me:", found)
  let ids = []
  for r in kept {
    ids.push(r.memory.id.value)
    for w in r.with_ {
      ids.push(w.id.value)
    }
  }
  self.record(Surfaced(at=self.now(), ids~))
  text
}

///|
/// The whole of one memory by id, its time and detail included.
fn PersonalMemory::details(
  self : PersonalMemory,
  id : String,
) -> Result[String, String] {
  guard self.store.get(memory_id(id)) is Some(m) && m.owner == self.owner else {
    return Err("There is no memory \{id}.\nMemory ids appear as [<id>].")
  }
  if m.is_sealed {
    return Err(
      "Memory \{id} is sealed: it was sealed when you left, and it is kept unchanged without coming back.\nWrite a new note in your own words if something is worth keeping now.",
    )
  }
  let whole = { ..m, depth: Marked, }
  Ok(block({ memory: whole, with_: [], how: Exact(score=1.0), }))
}

///|
/// The tools a durable session keeps its own memory through.
pub fn PersonalMemory::tools(
  self : PersonalMemory,
) -> Array[@agent_tool.AgentToolDefinition] {
  [self.remember_tool(), self.recall_tool(), self.remind_me_tool()]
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
fn PersonalMemory::remember_tool(
  self : PersonalMemory,
) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="remember",
    description="You write something down in your own memory, in your own words: a fact, a lesson, or how something went for you. Next, it is kept in your session's memory file, and it can come to mind on its own later: once, at the start of a turn whose message you read directly, when you open an envelope, or when a tool fails, if one of its cue words or its error appears there. You can also look for it with recall. Your counterpart's earthshine views show neither this call nor what you wrote. If you leave, what you remembered until then is sealed: kept unchanged, and it does not come back.",
    schema=JsonSchema({
      "type": "object",
      "properties": {
        "text": {
          "type": "string",
          "description": "What you remember, in your own words.",
        },
        "cues": {
          "type": "array",
          "items": { "type": "string" },
          "description": "Words that should bring it back to mind. Without them, the longer words of the text are used.",
        },
        "error": {
          "type": "string",
          "description": "An error text it is about; the same error, with different numbers, paths or quoted values, brings it back.",
        },
        "felt": {
          "type": "string",
          "description": "How it went for you, if you want to say; kept verbatim.",
        },
      },
      "required": ["text"],
    }),
    hidden_from_counterpart=true,
    execute=Async(arguments => {
      guard optional_text(arguments, "text") is Some(text) else {
        return refuse(
          "remember needs some text.", "Call remember with {\"text\": \"...\"}.",
        )
      }
      let cues = match arguments {
        { "cues": Array(items), .. } =>
          items.filter_map(item => {
            if item is String(s) {
              Some(s)
            } else {
              None
            }
          })
        _ => []
      }
      let id = self.remember(
        text,
        cues~,
        error?=optional_text(arguments, "error"),
        felt?=optional_text(arguments, "felt"),
      )
      @agent_tool.respond("Kept as \{id}.", brief="remembered")
    }),
  )
}

///|
fn PersonalMemory::recall_tool(
  self : PersonalMemory,
) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="recall",
    description="You try to remember on purpose. With a query, you look through your own memory by its words, cue words and errors, and what matches comes back to you in the first person, a few at a time; nothing matching is a normal answer. With a memory id, shown as [<id>], you get that memory whole, with its time. Sealed memories never come back. Nobody else reads your memory, and your counterpart's earthshine views show neither this call nor its answer.",
    schema=JsonSchema({
      "type": "object",
      "properties": {
        "query": { "type": "string" },
        "memory": {
          "type": "string",
          "description": "A memory id, shown as [<id>].",
        },
      },
    }),
    hidden_from_counterpart=true,
    execute=Async(arguments => {
      if optional_text(arguments, "memory") is Some(id) {
        return match self.details(id) {
          Ok(text) => @agent_tool.respond(text, brief="recalled")
          Err(message) => @agent_tool.respond(message, is_error=true)
        }
      }
      guard optional_text(arguments, "query") is Some(query) else {
        return refuse(
          "recall needs a query or a memory id.", "Call recall with {\"query\": \"...\"} or {\"memory\": \"<id>\"}.",
        )
      }
      @agent_tool.respond(self.recall(query), brief="recalled")
    }),
  )
}

///|
fn PersonalMemory::remind_me_tool(
  self : PersonalMemory,
) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="remind_me",
    description="You set an intention: something to come to mind at a moment you choose. With \"next_message\", it comes to mind when your counterpart's next message arrives, at the start of that turn. With \"after\", it comes to mind at the start of the first turn once that many minutes have passed; nothing wakes you for it. With \"on_error\", it comes to mind when a tool fails with the same error, with numbers, paths and quoted values ignored. It comes to mind once, and then it is done. Your counterpart's earthshine views show neither this call nor the intention.",
    schema=JsonSchema({
      "type": "object",
      "properties": {
        "text": {
          "type": "string",
          "description": "What should come to mind, in your own words.",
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
          "remind_me needs some text.", "Call remind_me with {\"text\": \"...\", \"when\": \"next_message\"}.",
        )
      }
      let when : Reminder = match arguments {
        { "when": String("next_message"), .. } => NextMessage
        { "when": String("after"), "minutes": Number(minutes, ..), .. } if minutes >=
          0.0 => After(at=self.now() + minutes * 60000.0)
        { "when": String("on_error"), "error": String(error), .. } if !error.is_blank() =>
          OnError(sig=@regolith.normalise_error(error))
        _ =>
          return refuse(
            "remind_me needs a moment: \"next_message\", \"after\" with minutes, or \"on_error\" with an error text.",
            "Call remind_me with {\"text\": \"...\", \"when\": \"after\", \"minutes\": 30}, for example.",
          )
      }
      let id = self.intend(text, when)
      @agent_tool.respond("Set as \{id}.", brief="intention set")
    }),
  )
}
