///|
/// What brings memories to mind.
#derive(Eq, Debug)
pub(all) enum Trigger {
  /// The session starts.
  Start
  /// The session wakes.
  Waking
  /// A tool error with this normalised signature.
  ToolError(String)
  /// A path touched for the first time.
  FirstTouch(String)
  /// A tool about to be called.
  ToolAbout(String)
  /// An envelope opened, from this counterpart.
  EnvelopeOpened(String)
  /// An intention that is due.
  IntentionDue(@vocab.MemoryId)
  /// The session tries to remember on purpose.
  Remember(String)
}

///|
/// How a memory matched. For maintainers' logs; never presented.
#derive(Eq, Debug)
pub(all) enum Match {
  /// By shared features, weighted by rarity.
  Exact(score~ : Double)
  /// By BM25 over the words.
  Lexical(score~ : Double)
}

///|
/// A memory that comes to mind, with the memories that come with it: its
/// superseders if it was superseded, and for a deep one the newer memories
/// that share a feature with it.
#derive(Eq, Debug)
pub(all) struct Recalled {
  memory : Memory
  with_ : Array[Memory]
  how : Match
}

///|
/// The cap on how many memories come to mind in one step. It depends on the
/// model. Placeholder: 3.
#derive(Eq, Debug)
pub(all) struct SurfaceParams {
  per_step : Int32
}

///|
/// Placeholder: three per step.
pub fn SurfaceParams::default() -> SurfaceParams {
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
  match m.own_words {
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
  cues : Array[Feature],
) -> Array[(Memory, Double)] {
  let df : Map[Feature, Int32] = Map([])
  for m in pool {
    let seen : Array[Feature] = []
    for f in m.features {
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
    for f in cues {
      if m.features.contains(f) {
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
/// What comes to mind. Only the owner's memories; never sealed or planted
/// ones; never one in `already`; at most `per_step`. Exact feature matches
/// come first, each feature weighted `ln(1 + N / df)`; for `Remember`, BM25
/// over `core` and `own_words` follows. Nothing matching gives an empty array,
/// which is a normal result.
///
/// A superseded memory comes only together with what superseded it, and is
/// left out when any of those is sealed, planted or already surfaced. A deep
/// memory comes with every newer current memory that shares a feature with it,
/// newest first. The `with_` memories do not count against `per_step`.
/// Intentions surface through `IntentionDue` only.
pub fn surface(
  store : Store,
  owner : @vocab.SessionId,
  trigger : Trigger,
  cues : Array[Feature],
  already : @hashset.HashSet[@vocab.MemoryId],
  params : SurfaceParams,
) -> Array[Recalled] {
  if params.per_step <= 0 {
    return []
  }
  let all = store.latest()
  let ok = (m : Memory) => m.owner == owner && !m.is_sealed && !m.planted
  let pool = all.filter(m => ok(m) && !(m.kind is Intention(..)))
  let candidates : Array[(Memory, Match)] = match trigger {
    IntentionDue(id) =>
      match all.search_by(m => m.id == id) {
        Some(i) if ok(all[i]) && all[i].kind is Intention(fired=false, ..) =>
          [(all[i], Exact(score=1.0))]
        _ => []
      }
    _ => {
      let all_cues : Array[Feature] = []
      let implicit : Array[Feature] = match trigger {
        ToolError(sig) => [ErrorSig(sig)]
        FirstTouch(p) => [Path(p)]
        ToolAbout(t) => [Tool(t)]
        EnvelopeOpened(c) => [Counterpart(c)]
        _ => []
      }
      for f in cues + implicit {
        if !all_cues.contains(f) {
          all_cues.push(f)
        }
      }
      let exact = exact_matches(pool, all_cues)
      let found : Array[(Memory, Match)] = exact.map(p => {
        (p.0, Exact(score=p.1))
      })
      if trigger is Remember(q) {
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
    if m.depth is Deep {
      let newer = pool.filter(x => {
        x.recorded > m.recorded &&
        x.id != m.id &&
        store.superseded_by(x.id) is None &&
        free(x.id) &&
        !chain.contains(x.id) &&
        x.features.any(f => m.features.contains(f))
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
