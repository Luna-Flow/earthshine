///|
/// What shared memory keeps of an episode: its shape, without identity.
#derive(Eq, Debug)
pub(all) struct Lesson {
  shape : Array[Keyword]
  outcome : String
  /// As recorded when the episode was encoded; `None` when nobody knew, and
  /// never guessed afterwards.
  attribution : @vocab.Attribution?
  /// The session's own words, only for a note it passed on, as written.
  words : String?
}

///|
/// The words of `core` with every name the memory carries as a `Counterpart`
/// keyword replaced by "someone". Longer names go first, so that a name that
/// contains another is replaced whole.
fn without_names(core : String, keywords : Array[Keyword]) -> String {
  let names : Array[String] = []
  for f in keywords {
    if f is Counterpart(n) && !n.is_empty() && !names.contains(n) {
      names.push(n)
    }
  }
  names.sort_by((a, b) => compare(b.length(), a.length()))
  let mut out = core
  for n in names {
    out = out.replace_all(old=n, new="someone")
  }
  out
}

///|
/// A path without what could name a person: a home directory prefix
/// (`/Users/<name>/` or `/home/<name>/`) becomes `~/`, and any segment equal to
/// one of `names` is dropped.
fn scrub_path(path : String, names : Array[String]) -> String {
  let parts : Array[String] = []
  for seg in path.split("/") {
    parts.push(seg.to_owned())
  }
  let home = parts.length() >= 3 &&
    parts[0].is_empty() &&
    (parts[1] == "Users" || parts[1] == "home") &&
    !parts[2].is_empty()
  let kept : Array[String] = []
  for i in (if home { 3 } else { 0 })..<parts.length() {
    if !names.contains(parts[i]) {
      kept.push(parts[i])
    }
  }
  if home {
    "~" + kept.map(seg => "/" + seg).join("")
  } else {
    kept.join("/")
  }
}

///|
/// Strips identity from what a session passes on, reading only the current
/// versions of its own memories, so an earlier version from before it was disabled
/// cannot leak. Only automatic records and notes marked to pass on, and never disabled,
/// injected or unconfirmed outside content, and never a memory whose source is
/// the counterpart: its core is the counterpart's words. `Counterpart` and
/// `Word` keywords are removed from the shape, the assessments of automatic records too,
/// and every name a memory carries as a `Counterpart` keyword is replaced by
/// "someone" in its core. Path keywords keep their place but lose a home
/// directory prefix (it becomes `~/`) and any segment that is a counterpart's
/// name, so a path cannot name a person. A passed-on note keeps its words as written.
///
/// Attribution is carried over as recorded at encoding; it is never inferred
/// here.
pub fn consolidate(store : Store, owner : @vocab.SessionId) -> Array[Lesson] {
  let out = []
  for m in store.current() {
    let passes = match m.kind {
      AutomaticRecord => true
      Note(pass_on~, ..) => pass_on
      _ => false
    }
    let unconfirmed = m.source is Outside(_) && !m.confirmed
    if m.owner == owner &&
      passes &&
      !m.is_disabled &&
      !m.injected &&
      !unconfirmed &&
      !(m.source is Counterpart) {
      let names : Array[String] = []
      for f in m.keywords {
        if f is Counterpart(n) && !n.is_empty() {
          names.push(n)
        }
      }
      let shape : Array[Keyword] = []
      for f in m.keywords {
        if !(f is (Counterpart(_) | Word(_))) {
          let f = match f {
            Path(p) => Path(scrub_path(p, names))
            other => other
          }
          if !shape.contains(f) {
            shape.push(f)
          }
        }
      }
      let words = match m.kind {
        Note(..) => m.assessment
        _ => None
      }
      out.push({
        shape,
        outcome: without_names(m.core, m.keywords),
        attribution: m.attribution,
        words,
      })
    }
  }
  out
}
