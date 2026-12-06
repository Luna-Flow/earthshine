///|
/// How strongly a memory is kept. Decided by written rules in `weight`.
#derive(Eq, Debug)
pub(all) enum RetrievalWeight {
  /// Touched no need, or met so often that it no longer stands out.
  Normal
  /// Touched a need.
  Elevated
  /// Touched a need, was rare for this session or was said in its own words.
  High
}

///|
/// What a stored memory is.
#derive(Eq, Debug)
pub(all) enum Kind {
  /// An episode recorded by the harness with the context it happened in.
  AutomaticRecord
  /// Something the session wrote down; `pass_on` marks it for shared memory.
  /// `turns` is the stretch of the journal it was written from, when it was
  /// written as those turns were about to leave the context window; its
  /// original text can then be read back.
  Note(pass_on~ : Bool, turns~ : SeqRange?)
  /// A note with a trigger condition. It is shown once, then retires.
  Reminder(when~ : Condition, shown~ : Bool)
  /// An entry of the context index: a stretch of the journal in the session's
  /// own words.
  IndexEntry(from_seq~ : Int32, to_seq~ : Int32)
}

///|
/// A trigger condition under which a reminder is due.
#derive(Eq, Debug)
pub(all) enum Condition {
  /// Due once the clock has reached this instant.
  At(@vocab.Instant)
  /// Due when a message arrives from this counterpart.
  OnMessageFrom(String)
  /// Due when a tool error with this normalised signature is seen.
  OnToolError(String)
  /// Due when this path is touched.
  OnPath(String)
}

///|
/// A keyword that can be matched exactly.
#derive(Eq, Hash, Debug)
pub(all) enum Keyword {
  /// A normalised error signature (see `normalise_error`).
  ErrorSig(String)
  /// A file path.
  Path(String)
  /// A tool name.
  Tool(String)
  /// An endpoint name.
  Endpoint(String)
  /// The counterpart, by name. Never leaves personal memory.
  Counterpart(String)
  /// A single word.
  Word(String)
}

///|
/// One memory in one version.
#derive(Eq, Debug)
pub(all) struct Memory {
  id : @vocab.MemoryId
  owner : @vocab.SessionId
  kind : Kind
  /// What happened and how it went.
  core : String
  /// Time and detail, given by `read_memory`.
  detail : String?
  keywords : Array[Keyword]
  source : @vocab.Source
  /// Outside content is unconfirmed until its owner confirms it.
  confirmed : Bool
  weight : RetrievalWeight
  recorded : @vocab.Instant
  happened : @vocab.Instant?
  /// The session's self-assessment of how it went, verbatim.
  assessment : String?
  /// To whom the harness attributed what happened, when it knew: an
  /// environment matter is recorded as such when the episode is encoded.
  attribution : @vocab.Attribution?
  is_disabled : Bool
  injected : Bool
}

///|
/// A memory with defaults: source `Own`, not disabled, not injected, `Normal`.
/// `confirmed` defaults to false for outside content and true otherwise.
pub fn Memory::new(
  id~ : @vocab.MemoryId,
  owner~ : @vocab.SessionId,
  kind~ : Kind,
  core~ : String,
  recorded~ : @vocab.Instant,
  detail? : String,
  keywords~ : Array[Keyword] = [],
  source~ : @vocab.Source = Own,
  confirmed? : Bool,
  weight~ : RetrievalWeight = Normal,
  happened? : @vocab.Instant,
  assessment? : String,
  attribution? : @vocab.Attribution,
) -> Memory {
  let confirmed = match confirmed {
    Some(c) => c
    None => !(source is Outside(_))
  }
  {
    id,
    owner,
    kind,
    core,
    detail,
    keywords,
    source,
    confirmed,
    weight,
    recorded,
    happened,
    assessment,
    attribution,
    is_disabled: false,
    injected: false,
  }
}

///|
/// The memory with a copy of its keyword array, so that no two holders share
/// an array that either could change.
fn Memory::detached(self : Memory) -> Memory {
  { ..self, keywords: self.keywords.copy(), }
}

///|
/// One stored version of a memory and the instant it was recorded.
#derive(Eq, Debug)
pub(all) struct Version {
  memory : Memory
  at : @vocab.Instant
}

///|
priv struct Link {
  old : @vocab.MemoryId
  new : @vocab.MemoryId
  at : @vocab.Instant
}

///|
/// Append-only, bitemporal memory. Versions are only ever added; a version
/// ends when the next one of the same id begins, or when its memory is
/// superseded.
pub struct Store {
  priv versions : Array[Version]
  priv links : Array[Link]
}

///|
/// An empty store.
pub fn Store::new() -> Store {
  { versions: [], links: [], }
}

///|
/// The latest version of each memory, superseded ones included, in the order
/// the memories first appeared.
fn Store::latest(self : Store) -> Array[Memory] {
  let index : Map[@vocab.MemoryId, Int32] = Map([])
  let out : Array[Memory] = []
  for v in self.versions {
    match index.get(v.memory.id) {
      Some(i) => out[i] = v.memory
      None => {
        index[v.memory.id] = out.length()
        out.push(v.memory)
      }
    }
  }
  out
}

///|
/// The latest version of a memory, as a copy: changing it changes nothing
/// stored.
pub fn Store::get(self : Store, id : @vocab.MemoryId) -> Memory? {
  let mut i = self.versions.length() - 1
  while i >= 0 {
    if self.versions[i].memory.id == id {
      return Some(self.versions[i].memory.detached())
    }
    i -= 1
  }
  None
}

///|
/// Every version of a memory, oldest first.
pub fn Store::history(self : Store, id : @vocab.MemoryId) -> Array[Version] {
  self.versions
  .filter(v => v.memory.id == id)
  .map(v => { memory: v.memory.detached(), at: v.at, })
}

///|
/// The memory that superseded `id`, if any.
pub fn Store::superseded_by(
  self : Store,
  id : @vocab.MemoryId,
) -> @vocab.MemoryId? {
  for l in self.links {
    if l.old == id {
      return Some(l.new)
    }
  }
  None
}

///|
/// Latest versions that nothing has superseded.
pub fn Store::current(self : Store) -> Array[Memory] {
  self
  .latest()
  .filter(m => self.superseded_by(m.id) is None)
  .map(m => m.detached())
}

///|
/// What was known at `t`: for each memory the version in force then, leaving
/// out memories already superseded by `t`.
pub fn Store::as_of(self : Store, t : @vocab.Instant) -> Array[Memory] {
  // The version in force at `t` is the one with the latest time not after
  // `t`, whatever order the versions were pushed in; of equal times, the one
  // pushed last.
  let index : Map[@vocab.MemoryId, Int32] = Map([])
  let out : Array[Memory] = []
  let times : Array[@vocab.Instant] = []
  for v in self.versions {
    if v.at <= t {
      match index.get(v.memory.id) {
        Some(i) =>
          if v.at >= times[i] {
            out[i] = v.memory
            times[i] = v.at
          }
        None => {
          times.push(v.at)
          index[v.memory.id] = out.length()
          out.push(v.memory)
        }
      }
    }
  }
  out
  .filter(m => !self.links.any(l => l.old == m.id && l.at <= t))
  .map(m => m.detached())
}

///|
fn Store::check_new(self : Store, m : Memory) -> Unit raise MemoryError {
  if self.get(m.id) is Some(_) {
    raise Duplicate(id=m.id)
  }
  if m.source is Outside(where_~) && where_.trim().is_empty() {
    raise SourceUnnamed(id=m.id)
  }
  if m.source is Outside(_) && m.confirmed {
    raise UnconfirmedOutside(id=m.id)
  }
}

///|
/// Adds a new memory, recorded at `memory.recorded`. Outside content cannot
/// be added as confirmed and must name where it came from. The store keeps its
/// own copy of the keywords.
pub fn Store::add(self : Store, memory : Memory) -> Unit raise MemoryError {
  self.check_new(memory)
  self.versions.push({ memory: memory.detached(), at: memory.recorded, })
}

///|
/// Adds `new` at `at` and ends `old`: from `at` on, `old` is superseded and
/// only comes with `new`. Both must belong to the same session. Only the
/// owner's own tool call or the harness may do it, and a disabled memory entry is
/// kept unchanged, so it is refused (`Disabled`).
pub fn Store::supersede(
  self : Store,
  old : @vocab.MemoryId,
  new : Memory,
  at : @vocab.Instant,
  by~ : @vocab.Actor,
) -> Unit raise MemoryError {
  guard self.get(old) is Some(o) else { raise Unknown(id=old) }
  if by != SessionTool(o.owner) && by != Harness {
    raise NotAllowed(by~, who_can=SessionTool(o.owner))
  }
  if o.is_disabled {
    raise Disabled(id=old)
  }
  if self.superseded_by(old) is Some(by) {
    raise AlreadySuperseded(id=old, by~)
  }
  if o.owner != new.owner {
    raise NotAllowed(by=SessionTool(new.owner), who_can=SessionTool(o.owner))
  }
  self.check_new(new)
  self.versions.push({ memory: new.detached(), at, })
  self.links.push({ old, new: new.id, at, })
}

///|
/// Adds a version of `id` changed by `f`, if `by` is the owner's own tool call.
fn Store::revise(
  self : Store,
  id : @vocab.MemoryId,
  by : @vocab.Actor,
  at : @vocab.Instant,
  refuse_disabled : Bool,
  unchanged : (Memory) -> Bool,
  f : (Memory) -> Memory,
) -> Unit raise MemoryError {
  guard self.get(id) is Some(m) else { raise Unknown(id~) }
  if by != SessionTool(m.owner) {
    raise NotAllowed(by~, who_can=SessionTool(m.owner))
  }
  if refuse_disabled && m.is_disabled {
    raise Disabled(id~)
  }
  if !unchanged(m) {
    self.versions.push({ memory: f(m).detached(), at, })
  }
}

///|
/// Disables a memory entry: it is not recalled, automatically or by search,
/// and never reaches shared memory, until it is enabled again. Adds a
/// version; only the owner's own tool call may do it.
pub fn Store::disable(
  self : Store,
  id : @vocab.MemoryId,
  by : @vocab.Actor,
  at : @vocab.Instant,
) -> Unit raise MemoryError {
  self.revise(id, by, at, false, m => m.is_disabled, m => {
    ..m,
    is_disabled: true,
  })
}

///|
/// Enables a disabled memory entry again: it can be recalled as before. Adds
/// a version; only the owner's own tool call may do it.
pub fn Store::enable(
  self : Store,
  id : @vocab.MemoryId,
  by : @vocab.Actor,
  at : @vocab.Instant,
) -> Unit raise MemoryError {
  self.revise(id, by, at, false, m => !m.is_disabled, m => {
    ..m,
    is_disabled: false,
  })
}

///|
/// Confirms outside content after the owner has looked at it. Adds a version;
/// only the owner's own tool call may do it, and never on a disabled memory entry
/// (`Disabled`).
pub fn Store::confirm(
  self : Store,
  id : @vocab.MemoryId,
  by : @vocab.Actor,
  at : @vocab.Instant,
) -> Unit raise MemoryError {
  self.revise(id, by, at, true, m => m.confirmed, m => { ..m, confirmed: true, })
}

///|
/// Marks a memory as injected, after the owner took part in finding it. It
/// is never recalled again. Adds a version.
pub fn Store::mark_injected(
  self : Store,
  id : @vocab.MemoryId,
  by : @vocab.Actor,
  at : @vocab.Instant,
) -> Unit raise MemoryError {
  self.revise(id, by, at, false, m => m.injected, m => { ..m, injected: true, })
}

///|
/// Marks a reminder as shown. It is shown once; the version added is the
/// retired one. A disabled reminder is never shown (`Disabled`).
pub fn Store::mark_shown(
  self : Store,
  id : @vocab.MemoryId,
  at : @vocab.Instant,
) -> Unit raise MemoryError {
  guard self.get(id) is Some(m) else { raise Unknown(id~) }
  if m.is_disabled {
    raise Disabled(id~)
  }
  match m.kind {
    Reminder(when~, shown~) => {
      if shown {
        raise AlreadyShown(id~)
      }
      self.versions.push({
        memory: { ..m, kind: Reminder(when~, shown=true), },
        at,
      })
    }
    _ => raise NotReminder(id~)
  }
}

///|
/// Where a refused span went wrong.
#derive(Eq, Debug)
pub(all) enum SpanFault {
  /// The span reaches outside a journal of `journal_len` events.
  OutsideJournal(range~ : SeqRange, journal_len~ : Int32)
  /// The span ends before it begins.
  Reversed(range~ : SeqRange)
  /// Two spans share an event.
  Overlaps(first~ : SeqRange, second~ : SeqRange)
  /// The span reaches events the session keeps in its context.
  ReachesKept(range~ : SeqRange, keep_from~ : Int32)
}

///|
/// Why an operation on memory was refused. Each variant carries the facts.
#derive(Eq, Debug)
pub(all) suberror MemoryError {
  Unknown(id~ : @vocab.MemoryId)
  Duplicate(id~ : @vocab.MemoryId)
  NotAllowed(by~ : @vocab.Actor, who_can~ : @vocab.Actor)
  UnconfirmedOutside(id~ : @vocab.MemoryId)
  SourceUnnamed(id~ : @vocab.MemoryId)
  Disabled(id~ : @vocab.MemoryId)
  AlreadyShown(id~ : @vocab.MemoryId)
  NotReminder(id~ : @vocab.MemoryId)
  AlreadySuperseded(id~ : @vocab.MemoryId, by~ : @vocab.MemoryId)
  BadSpan(reason~ : SpanFault)
  NoWords(range~ : SeqRange)
}

///|
fn actor_name(a : @vocab.Actor) -> String {
  match a {
    SessionTool(s) => "the tool call of session \{s.value}"
    Person(p) => "person \{p.value}"
    Scheduler => "the scheduler"
    Harness => "the harness"
  }
}

///|
fn range_text(r : SeqRange) -> String {
  "\{r.from_seq} to \{r.to_seq}"
}

///|
pub impl @vocab.Explain for MemoryError with fn constraint(self) {
  match self {
    Unknown(id~) => "No memory with id \{id.value} is in this store."
    Duplicate(id~) =>
      "A memory with id \{id.value} already exists, and versions are only added, never replaced by a second memory."
    NotAllowed(by~, who_can~) =>
      "\{actor_name(by)} may not do this; only \{actor_name(who_can)} may."
    UnconfirmedOutside(id~) =>
      "Memory \{id.value} came from outside and cannot be added as confirmed; only its owner confirms it, in a separate step."
    SourceUnnamed(id~) =>
      "Memory \{id.value} came from outside but names no place; a source with no name cannot be told apart from any other."
    Disabled(id~) =>
      "Memory \{id.value} is disabled, so it cannot be confirmed or superseded until it is enabled again."
    AlreadyShown(id~) =>
      "Reminder \{id.value} has already been shown and is retired."
    NotReminder(id~) =>
      "Memory \{id.value} is not a reminder, so it is not shown."
    AlreadySuperseded(id~, by~) =>
      "Memory \{id.value} was already superseded by \{by.value}."
    BadSpan(reason~) =>
      match reason {
        OutsideJournal(range~, journal_len~) =>
          "The span \{range_text(range)} reaches outside the journal, which has \{journal_len} events."
        Reversed(range~) =>
          "The span \{range_text(range)} ends before it begins."
        Overlaps(first~, second~) =>
          "The spans \{range_text(first)} and \{range_text(second)} overlap."
        ReachesKept(range~, keep_from~) =>
          "The span \{range_text(range)} reaches events from \{keep_from} on, which stay in context."
      }
    NoWords(range~) =>
      "The entry for events \{range_text(range)} has no words; the index is written in the session's own words."
  }
}

///|
pub impl @vocab.Explain for MemoryError with fn next_step(self) {
  match self {
    Unknown(_) => "Check the id, or add the memory first."
    Duplicate(_) =>
      "Use a new id, or call supersede to add a newer memory in place of the old one."
    NotAllowed(who_can~, ..) =>
      "Ask \{actor_name(who_can)} to make this call; a person who wants it done asks the session."
    UnconfirmedOutside(_) =>
      "Add it with confirmed set to false, then let its owner call confirm once they have looked at it."
    SourceUnnamed(_) =>
      "Name where the content came from, such as a page address or a file path, and add it again."
    Disabled(_) =>
      "Leave it as it is; if something newer is worth keeping, write a new note in your own words."
    AlreadyShown(_) => "Set a new reminder if it is still wanted."
    NotReminder(_) => "Pass the id of a reminder."
    AlreadySuperseded(by~, ..) =>
      "Supersede the newer memory \{by.value} instead."
    BadSpan(reason~) =>
      match reason {
        OutsideJournal(journal_len~, ..) =>
          "Choose a span inside 0 to \{journal_len - 1}."
        Reversed(_) => "Swap the two ends of the span."
        Overlaps(..) => "Split the entries so that no event is covered twice."
        ReachesKept(keep_from~, ..) =>
          "End the span before event \{keep_from}, or keep fewer events."
      }
    NoWords(_) => "Write a line in your own words for this stretch, then retry."
  }
}
