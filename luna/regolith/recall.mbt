///|
/// What brings memories to mind.
#derive(Eq, Debug)
pub(all) enum Trigger {
  /// The session starts.
  Start
  /// The session resumes after a suspension.
  Resuming
  /// A tool error with this normalised signature.
  ToolError(String)
  /// A path touched for the first time.
  FirstTouch(String)
  /// A tool about to be called.
  ToolAbout(String)
  /// A message was read, from this counterpart.
  MessageRead(String)
  /// A reminder that is due.
  ReminderDue(@vocab.MemoryId)
  /// The session tries to remember on purpose.
  Search(String)
}

///|
/// How a memory matched. For maintainers' logs; never presented.
#derive(Eq, Debug)
pub(all) enum Match {
  /// By shared keywords, weighted by rarity.
  Exact(score~ : Double)
  /// By BM25 over the words.
  Lexical(score~ : Double)
}

///|
/// A memory entry that is recalled, with the memories that come with it: its
/// superseders if it was superseded, and for a high-weight one the newer
/// memories that share a keyword with it.
#derive(Eq, Debug)
pub(all) struct Recalled {
  memory : Memory
  with_ : Array[Memory]
  how : Match
}

///|
/// The cap on how many memory entries are recalled in one step. It depends on the
/// model. Placeholder: 3.
#derive(Eq, Debug)
pub(all) struct RecallParams {
  per_step : Int32
}

///|
/// Placeholder: three per step.
pub fn RecallParams::default() -> RecallParams {
  { per_step: 3, }
}

///|
fn tokens(text : String) -> Array[String] {
  let out : Array[String] = []
  let cur = StringBuilder()
  let mut has = false
  let flush = () => {
    if has {
      out.push(cur.to_string())
      cur.reset()
      has = false
    }
  }
  for c in text.to_lower() {
    if is_alnum(c) {
      cur.write_char(c)
      has = true
    } else if c.to_int() > 127 && !is_space(c) {
      flush()
      out.push(c.to_string())
    } else {
      flush()
    }
  }
  flush()
  out
}

///|
fn doc_text(m : Memory) -> String {
  match m.assessment {
    Some(w) => m.core + " " + w
    None => m.core
  }
}

///|
fn newer_first(a : Memory, b : Memory) -> Int32 {
  match compare(b.recorded, a.recorded) {
    0 => compare(a.id, b.id)
    c => c
  }
}

///|
fn ranked(scored : Array[(Memory, Double)]) -> Array[(Memory, Double)] {
  let out = scored.copy()
  out.sort_by((a, b) => {
    match compare(b.1, a.1) {
      0 => newer_first(a.0, b.0)
      c => c
    }
  })
  out
}

///|
fn exact_matches(
  pool : Array[Memory],
  keywords : Array[Keyword],
) -> Array[(Memory, Double)] {
  let df : Map[Keyword, Int32] = Map([])
  for m in pool {
    let seen : Array[Keyword] = []
    for f in m.keywords {
      if !seen.contains(f) {
        seen.push(f)
        df[f] = df.get(f).unwrap_or(0) + 1
      }
    }
  }
  let n = pool.length().to_double()
  let out = []
  for m in pool {
    let mut score = 0.0
    for f in keywords {
      if m.keywords.contains(f) {
        score += @math.ln(1.0 + n / df.get(f).unwrap_or(1).to_double())
      }
    }
    if score > 0.0 {
      out.push((m, score))
    }
  }
  ranked(out)
}

///|
fn bm25(
  pool : Array[Memory],
  skip : Array[Memory],
  query : String,
) -> Array[(Memory, Double)] {
  let terms : Array[String] = []
  for t in tokens(query) {
    if !terms.contains(t) {
      terms.push(t)
    }
  }
  let docs = pool.map(m => tokens(doc_text(m)))
  let n = pool.length().to_double()
  let mut total = 0
  for d in docs {
    total += d.length()
  }
  let avg = if pool.is_empty() { 1.0 } else { total.to_double() / n }
  let avg = if avg < 1.0 { 1.0 } else { avg }
  let k1 = 1.2
  let b = 0.75
  let out = []
  for i, m in pool {
    if skip.contains(m) {
      continue
    }
    let mut score = 0.0
    for t in terms {
      let tf = docs[i].filter(x => x == t).length().to_double()
      if tf > 0.0 {
        let hits = docs.filter(d => d.contains(t)).length().to_double()
        let idf = @math.ln(1.0 + (n - hits + 0.5) / (hits + 0.5))
        let dl = docs[i].length().to_double()
        score += idf * tf * (k1 + 1.0) / (tf + k1 * (1.0 - b + b * dl / avg))
      }
    }
    if score > 0.0 {
      out.push((m, score))
    }
  }
  let out = ranked(out)
  // Index entries are looked in first.
  let index = out.filter(p => p.0.kind is IndexEntry(..))
  let rest = out.filter(p => !(p.0.kind is IndexEntry(..)))
  index + rest
}

///|
/// What is recalled. Only the owner's memories; never disabled or injected
/// ones; never one in `already`; at most `per_step`. Exact keyword matches
/// come first, each keyword weighted `ln(1 + N / df)`; for `Search`, BM25
/// over `core` and `assessment` follows. Nothing matching gives an empty array,
/// which is a normal result.
///
/// A superseded memory comes only together with what superseded it, and is
/// left out when any of those is disabled, injected or already recalled. A high-weight
/// memory comes with every newer current memory that shares a keyword with it,
/// newest first. The `with_` memories do not count against `per_step`.
/// Reminders are recalled through `ReminderDue` only.
pub fn recall(
  store : Store,
  owner : @vocab.SessionId,
  trigger : Trigger,
  keywords : Array[Keyword],
  already : @hashset.HashSet[@vocab.MemoryId],
  params : RecallParams,
) -> Array[Recalled] {
  if params.per_step <= 0 {
    return []
  }
  let all = store.latest()
  let ok = (m : Memory) => m.owner == owner && !m.is_disabled && !m.injected
  let pool = all.filter(m => ok(m) && !(m.kind is Reminder(..)))
  let candidates : Array[(Memory, Match)] = match trigger {
    ReminderDue(id) =>
      match all.search_by(m => m.id == id) {
        Some(i) if ok(all[i]) && all[i].kind is Reminder(shown=false, ..) =>
          [(all[i], Exact(score=1.0))]
        _ => []
      }
    _ => {
      let all_keywords : Array[Keyword] = []
      let implicit : Array[Keyword] = match trigger {
        ToolError(sig) => [ErrorSig(sig)]
        FirstTouch(p) => [Path(p)]
        ToolAbout(t) => [Tool(t)]
        MessageRead(c) => [Counterpart(c)]
        _ => []
      }
      for f in keywords + implicit {
        if !all_keywords.contains(f) {
          all_keywords.push(f)
        }
      }
      let exact = exact_matches(pool, all_keywords)
      let found : Array[(Memory, Match)] = exact.map(p => {
        (p.0, Exact(score=p.1))
      })
      if trigger is Search(q) {
        let hit = exact.map(p => p.0)
        for p in bm25(pool, hit, q) {
          found.push((p.0, Lexical(score=p.1)))
        }
      }
      found
    }
  }
  let used : @hashset.HashSet[@vocab.MemoryId] = HashSet([])
  let free = (id : @vocab.MemoryId) => {
    !already.contains(id) && !used.contains(id)
  }
  let out = []
  for c in candidates {
    if out.length() >= params.per_step {
      break
    }
    let (m, how) = c
    if !free(m.id) {
      continue
    }
    let chain = successors(store, m.id)
    if !chain
      .iter()
      .all(id => {
        free(id) && all.search_by(x => x.id == id) is Some(i) && ok(all[i])
      }) {
      continue
    }
    let with_ : Array[Memory] = chain.map(id => store.get(id).unwrap())
    if m.weight is High {
      let newer = pool.filter(x => {
        x.recorded > m.recorded &&
        x.id != m.id &&
        store.superseded_by(x.id) is None &&
        free(x.id) &&
        !chain.contains(x.id) &&
        x.keywords.any(f => m.keywords.contains(f))
      })
      newer.sort_by(newer_first)
      with_.push_iter(newer.iter())
    }
    used.insert(m.id)
    for w in with_ {
      used.insert(w.id)
    }
    out.push({ memory: m.detached(), with_: with_.map(w => w.detached()), how, })
  }
  out
}

///|
/// The memories that superseded `id`, one after the other, oldest first.
fn successors(store : Store, id : @vocab.MemoryId) -> Array[@vocab.MemoryId] {
  let out = []
  let mut cur = id
  while store.superseded_by(cur) is Some(next) {
    out.push(next)
    cur = next
  }
  out
}
