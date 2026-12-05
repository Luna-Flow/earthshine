///|
/// A small memo table with a hard bound. Streaming re-renders the same text
/// many times, so an exact-key memo removes repeated work; the bound keeps a
/// long session from retaining every block it ever rendered. When either the
/// entry count or the total key size would be exceeded the whole table is
/// dropped, which is cheap and keeps the structure free of recency state.
priv struct BoundedCache[V] {
  entries : Map[String, V]
  max_entries : Int32
  max_chars : Int32
  mut chars : Int32
}

///|
fn[V] BoundedCache::new(
  max_entries : Int32,
  max_chars : Int32,
) -> BoundedCache[V] {
  { entries: {}, max_entries, max_chars, chars: 0, }
}

///|
fn[V] BoundedCache::get(self : BoundedCache[V], key : String) -> V? {
  self.entries.get(key)
}

///|
fn[V] BoundedCache::set(
  self : BoundedCache[V],
  key : String,
  value : V,
) -> Unit {
  // A single oversized key would evict everything for no lasting benefit.
  if key.length() > self.max_chars / 4 {
    return
  }
  if self.entries.contains(key) {
    self.entries.set(key, value)
    return
  }
  if self.entries.length() >= self.max_entries ||
    self.chars + key.length() > self.max_chars {
    self.entries.clear()
    self.chars = 0
  }
  self.entries.set(key, value)
  self.chars += key.length()
}

///|
/// Rendered stable chunks of streaming text, keyed by options plus the exact
/// chunk string.
let chunk_cache : BoundedCache[Array[@html.Html]] = BoundedCache::new(
  256, 1_000_000,
)

///|
/// Highlighted MoonBit fences, keyed by their source. Only closed fences are
/// stored, so a growing fence does not leave one entry per delta.
let highlight_cache : BoundedCache[@html.Html] = BoundedCache::new(128, 500_000)

///|
/// UML/PlantUML SVG results (`None` when the diagram does not compile), keyed
/// by source. Only closed fences reach the renderer.
let uml_cache : BoundedCache[String?] = BoundedCache::new(64, 500_000)

///|
/// Split text into chunks whose rendering is independent of each other, so the
/// concatenation of the chunks' renderings equals the rendering of the whole.
///
/// A boundary is placed after a blank line when the next non-blank line starts
/// at column 0 with a character that cannot continue or reopen any construct
/// that spans blank lines. The scan is deliberately conservative: when it is
/// unsure it stops placing boundaries for the rest of the text.
///
/// - Link reference and footnote definitions (`]:`) can change how earlier text
///   renders, so any text containing one is a single chunk.
/// - Inside a fenced code block (column 0 fence) blank lines never split. Any
///   other line that mentions a fence marker, and any line starting with `<`
///   (HTML blocks may run across blank lines), ends boundary placement.
/// - A line with a display-math delimiter (`$$`, `\[`) also ends placement,
///   since display math may run across blank lines.
/// - A next line starting with whitespace (indented code, list or item
///   continuation), a list marker (`-`, `*`, `+`, a digit) is never a boundary,
///   because a loose list continues across the blank line.
///
/// Each chunk except the last ends with its newline, so the chunks concatenate
/// to exactly `source`.
fn stable_chunks(source : String) -> Array[String] {
  if source.contains("]:") {
    return [source]
  }
  let lines = source.split("\n").map(line => line.to_owned()).collect()
  let chunks : Array[String] = []
  let mut start = 0
  let mut stopped = false
  let mut fence : (Char, Int32)? = None
  let mut i = 0
  while i < lines.length() && !stopped {
    let line = lines[i]
    match fence {
      Some((ch, size)) =>
        if line.length() > 0 && line[0].to_int() == ch.to_int() {
          let run = fence_run_length(line, ch)
          if run >= size && line[run:].trim().is_empty() {
            fence = None
          }
        } else if fence_run_length(line.trim_start(chars=" \t").to_owned(), ch) >=
          3 &&
          line.trim_start(chars=" \t").length() != line.length() {
          stopped = true
        }
      None => {
        let first = if line.length() > 0 { line[0].to_int() } else { 0 }
        if first == '`'.to_int() || first == '~'.to_int() {
          let ch = if first == '`'.to_int() { '`' } else { '~' }
          let run = fence_run_length(line, ch)
          if run >= 3 {
            if ch == '`' && line[run:].contains("`") {
              stopped = true
            } else {
              fence = Some((ch, run))
            }
          } else if line.contains("```") || line.contains("~~~") {
            stopped = true
          }
        } else if line.contains("```") ||
          line.contains("~~~") ||
          line.contains("$$") ||
          line.contains("\\[") ||
          line.trim_start(chars=" \t").has_prefix("<") {
          stopped = true
        } else if line.trim().is_empty() {
          let mut k = i + 1
          while k < lines.length() && lines[k].trim().is_empty() {
            k += 1
          }
          if k < lines.length() && starts_independent_block(lines[k]) {
            chunks.push(join_lines(lines, start, k) + "\n")
            start = k
          }
          i = k - 1
        }
      }
    }
    i += 1
  }
  chunks.push(join_lines(lines, start, lines.length()))
  chunks
}

///|
fn join_lines(lines : Array[String], from : Int32, to : Int32) -> String {
  let buf = StringBuilder()
  for j in from..<to {
    if j > from {
      buf.write_char('\n')
    }
    buf.write_string(lines[j])
  }
  buf.to_string()
}

///|
fn fence_run_length(line : String, ch : Char) -> Int32 {
  let mut n = 0
  while n < line.length() && line[n].to_int() == ch.to_int() {
    n += 1
  }
  n
}

///|
/// A line that, following a blank line, can only start a new top-level block:
/// it begins in column 0 and is not a possible list marker.
fn starts_independent_block(line : String) -> Bool {
  guard line.length() > 0 else { return false }
  let c = line[0]
  c != ' ' &&
  c != '\t' &&
  c != '-' &&
  c != '*' &&
  c != '+' &&
  c != '\r' &&
  !(c >= '0' && c <= '9')
}
