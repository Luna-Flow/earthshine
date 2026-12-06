///|
/// A stretch of the journal, both ends included, by sequence number.
#derive(Eq, Debug)
pub(all) struct SeqRange {
  from_seq : Int32
  to_seq : Int32
}

///|
/// One entry of the context index: a stretch of the journal in words.
#derive(Eq, Debug)
pub(all) struct Entry {
  words : String
  range : SeqRange
}

///|
/// Checks the index a session wrote and returns it ordered by range. Refuses
/// a span outside the journal, a reversed span, overlapping spans and a span
/// that reaches events from `keep_from` on (`BadSpan`), and an entry with no
/// words (`NoWords`). The session writes the words; nothing else does.
pub fn compact(
  entries : Array[Entry],
  journal_len : Int32,
  keep_from : Int32,
) -> Array[Entry] raise MemoryError {
  for e in entries {
    let r = e.range
    if r.from_seq > r.to_seq {
      raise BadSpan(reason=Reversed(range=r))
    }
    if r.from_seq < 0 || r.to_seq >= journal_len {
      raise BadSpan(reason=OutsideJournal(range=r, journal_len~))
    }
    if r.to_seq >= keep_from {
      raise BadSpan(reason=ReachesKept(range=r, keep_from~))
    }
    if e.words.trim().is_empty() {
      raise NoWords(range=r)
    }
  }
  let sorted = entries.copy()
  sorted.sort_by_key(e => e.range.from_seq)
  for i in 1..<sorted.length() {
    let a = sorted[i - 1].range
    let b = sorted[i].range
    if b.from_seq <= a.to_seq {
      raise BadSpan(reason=Overlaps(first=a, second=b))
    }
  }
  sorted
}

///|
/// What the harness knows of one event of the journal.
#derive(Eq, Debug)
pub(all) struct JournalEvent {
  seq : Int32
  at : @vocab.Instant
  tool : String?
  files : Array[String]
}

///|
fn dedup(items : Array[String]) -> Array[String] {
  let out : Array[String] = []
  for s in items {
    if !out.contains(s) {
      out.push(s)
    }
  }
  out
}

///|
/// A plain index built from the journal when the session has not indexed:
/// every `every` events, their range, times, tools called and files touched.
/// It writes no summary.
pub fn mechanical_index(
  events : Array[JournalEvent],
  every : Int32,
) -> Array[Entry] {
  let size = if every < 1 { 1 } else { every }
  let out = []
  let mut start = 0
  while start < events.length() {
    let stop = if start + size < events.length() {
      start + size
    } else {
      events.length()
    }
    let chunk = events[start:stop]
    let mut lo = chunk[0].seq
    let mut hi = chunk[0].seq
    let mut t0 = chunk[0].at
    let mut t1 = chunk[0].at
    let tools = []
    let files = []
    for e in chunk {
      if e.seq < lo {
        lo = e.seq
      }
      if e.seq > hi {
        hi = e.seq
      }
      if e.at < t0 {
        t0 = e.at
      }
      if e.at > t1 {
        t1 = e.at
      }
      if e.tool is Some(t) {
        tools.push(t)
      }
      files.push_iter(e.files.iter())
    }
    let tools = dedup(tools)
    let files = dedup(files)
    let words = "events \{lo} to \{hi}, \{format_instant(t0)} to \{format_instant(t1)}, tools: \{list_or_none(tools)}, files: \{list_or_none(files)}"
    out.push({ words, range: { from_seq: lo, to_seq: hi, }, })
    start = stop
  }
  out
}

///|
fn list_or_none(items : Array[String]) -> String {
  if items.is_empty() {
    "none"
  } else {
    items.join(", ")
  }
}

///|
/// One page of a long text, counting pages from 0, and the number of pages
/// (at least 1). `size` is in characters; a page past the end is empty. The
/// whole text stays readable by walking the pages.
pub fn page(text : String, page : Int32, size : Int32) -> (String, Int32) {
  let size = if size < 1 { 1 } else { size }
  let chars : Array[Char] = []
  for c in text {
    chars.push(c)
  }
  let pages = if chars.is_empty() {
    1
  } else {
    (chars.length() + size - 1) / size
  }
  if page < 0 || page >= pages {
    return ("", pages)
  }
  let from = page * size
  let to = if from + size < chars.length() {
    from + size
  } else {
    chars.length()
  }
  let sb = StringBuilder()
  for i in from..<to {
    sb.write_char(chars[i])
  }
  (sb.to_string(), pages)
}

///|
/// An instant as `YYYY-MM-DD HH:MM UTC`.
pub fn format_instant(t : @vocab.Instant) -> String {
  let day_ms = 86400000L
  let mut days = t.ms / day_ms
  let mut rem = t.ms % day_ms
  if rem < 0L {
    rem += day_ms
    days -= 1L
  }
  let z = days + 719468L
  let era = (if z >= 0L { z } else { z - 146096L }) / 146097L
  let doe = z - era * 146097L
  let yoe = (doe - doe / 1460L + doe / 36524L - doe / 146096L) / 365L
  let doy = doe - (365L * yoe + yoe / 4L - yoe / 100L)
  let mp = (5L * doy + 2L) / 153L
  let d = doy - (153L * mp + 2L) / 5L + 1L
  let m = if mp < 10L { mp + 3L } else { mp - 9L }
  let y = yoe + era * 400L + (if m <= 2L { 1L } else { 0L })
  let hh = rem / 3600000L
  let mm = rem % 3600000L / 60000L
  "\{y}-\{pad2(m)}-\{pad2(d)} \{pad2(hh)}:\{pad2(mm)} UTC"
}

///|
fn pad2(n : Int64) -> String {
  if n < 10L {
    "0\{n}"
  } else {
    "\{n}"
  }
}

///|
/// Whether two stretches of the journal share an event.
pub fn SeqRange::overlaps(self : SeqRange, other : SeqRange) -> Bool {
  self.from_seq <= other.to_seq && other.from_seq <= self.to_seq
}

///|
/// The notes already written from `range`: those whose turns share an event
/// with it, in the order given. Disabled notes are left out. At compact the
/// session is shown their cores, so it need not keep the same thing twice.
pub fn kept_from(memories : Array[Memory], range : SeqRange) -> Array[Memory] {
  memories.filter(m => {
    !m.is_disabled &&
    m.kind is Note(turns=Some(turns), ..) &&
    turns.overlaps(range)
  })
}
