///|
/// How much text a reader takes inline, per model. The default is a
/// placeholder for experiments to set. Lengths count UTF-16 code units, as
/// `String::length` does.
#derive(Eq, Debug)
pub(all) struct Budget {
  inline_chars : Int32
}

///|
/// The placeholder budget.
pub fn Budget::default() -> Budget {
  { inline_chars: 8000, }
}

///|
/// Why text could not be handed over, given or read.
#derive(Eq, Debug)
pub(all) suberror LongTextError {
  /// A line range outside the text. `lines` is the number of lines it has.
  RangeOutOfBounds(from_line~ : Int32, count~ : Int32, lines~ : Int32)
  /// The sink could not store the text.
  SinkFailed(name~ : String, detail~ : String)
}

///|
pub impl @vocab.Explain for LongTextError with fn constraint(self) {
  match self {
    RangeOutOfBounds(from_line~, count~, lines~) =>
      if lines == 0 {
        "lines \{from_line} for \{count} asked, but the text is empty and has no lines"
      } else {
        "lines \{from_line} for \{count} asked, but the text has \{lines} lines: valid starts are 1 to \{lines} and count is at least 1"
      }
    SinkFailed(name~, detail~) =>
      "`\{name}` could not be written, so nothing was handed over: \{detail}"
  }
}

///|
pub impl @vocab.Explain for LongTextError with fn next_step(self) {
  match self {
    RangeOutOfBounds(lines~, ..) =>
      if lines == 0 {
        "Nothing can be read from an empty text."
      } else {
        "Ask again with from_line between 1 and \{lines}."
      }
    SinkFailed(..) =>
      "Nothing was lost on your side; try again, and if it keeps failing say so in a note."
  }
}

///|
/// Where long text is stored whole. The host implements it with files; a
/// sink returns the path of what it wrote.
pub(open) trait Sink {
  fn write(Self, name : String, text : String) -> String raise LongTextError
}

///|
/// What travels when a session hands text over.
#derive(Eq, Debug)
pub(all) enum Handover {
  /// The text itself, because it fits the budget.
  Inline(text~ : String)
  /// A file path. `summary` is present only when its author wrote one; `guide`
  /// is the mechanical reading guide, built without a model.
  File(path~ : String, summary~ : String?, guide~ : ReadingGuide)
}

///|
/// Hands `text` over. A text within the budget travels as it is. A longer one is
/// written whole to the sink and travels as its path. It is never rejected for
/// its length and never summarised for the author: with a summary the author
/// wrote, the handover carries it; with none (or a blank one) it carries only
/// the mechanical reading guide, and `Handover::notice` tells the author that
/// a summary may be added.
pub fn[S : Sink] hand_over(
  sink : S,
  budget : Budget,
  name : String,
  text : String,
  summary : String?,
) -> Handover raise LongTextError {
  if text.length() <= budget.inline_chars {
    return Inline(text~)
  }
  let path = sink.write(name, text)
  let summary = match summary {
    Some(s) if !s.trim().is_empty() => Some(s)
    _ => None
  }
  File(path~, summary~, guide=guide(Prose, text))
}

///|
/// What the author is told about a handover. For a file without a summary it
/// says the text was stored whole, what travels instead, and that a summary
/// may be added by handing the text over again with one.
pub fn Handover::notice(self : Handover) -> String {
  match self {
    Inline(..) => "The text fits the reader's budget and travels as written."
    File(path~, summary=Some(_), ..) =>
      "The text is stored whole in \{path} and travels as that path with your summary."
    File(path~, summary=None, guide~) =>
      "The text is stored whole in \{path} and travels as that path with a reading guide (\{guide.chars} characters, \{guide.lines} lines). You did not write a summary; you may add one by handing the text over again with it."
  }
}

///|
/// What kind of text is being given.
#derive(Eq, Debug)
pub(all) enum TextKind {
  Prose
  Log
  Prompt
  /// A person's own words: given whole, shortened by nothing.
  PersonWords
}

///|
/// The mechanical reading guide: built without a model.
#derive(Eq, Debug)
pub(all) struct ReadingGuide {
  chars : Int32
  lines : Int32
  /// Headings outside code fences: level, heading text, line number.
  outline : Array[(Int32, String, Int32)]
  /// Logs only: the first lines.
  first : Array[String]
  /// Logs only: the last lines, never repeating `first`.
  last : Array[String]
  /// Logs only: line number and text of lines that report errors.
  errors : Array[(Int32, String)]
}

///|
/// What a session is given.
#derive(Eq, Debug)
pub(all) enum Given {
  /// The text itself, because it fits the budget.
  Inline(text~ : String)
  /// The text was written whole to `path`; `head` is the first lines that fit
  /// the budget, ending at a line boundary.
  WrittenToFile(head~ : String, path~ : String, guide~ : ReadingGuide)
}

///|
fn lines_of(text : String) -> Array[String] {
  if text.length() == 0 {
    return []
  }
  let parts = text.split("\n").map(fn(p) { p.to_owned() }).collect()
  if parts[parts.length() - 1] == "" {
    ignore(parts.pop())
  }
  parts
}

///|
fn is_fence(line : String) -> Bool {
  let t = line.trim_start().to_owned()
  t.has_prefix("```") || t.has_prefix("~~~")
}

///|
fn heading_of(line : String) -> (Int32, String)? {
  let mut level = 0
  while level < line.length() && line[level] == '#' {
    level += 1
  }
  if level == 0 || level > 6 || level >= line.length() || line[level] != ' ' {
    return None
  }
  Some((level, line.clamped_view(start=level).trim().to_owned()))
}

///|
let error_patterns : Array[String] = [
  "error", "Error", "ERROR", "panic", "FAILED", "fatal",
]

///|
fn is_error_line(line : String) -> Bool {
  error_patterns.iter().any(fn(p) { line.contains(p) })
}

///|
const GUIDE_EDGE : Int32 = 5

///|
/// The reading guide of `text`. Headings inside code fences are not headings.
/// For logs it also lists the first and last lines and every error line.
pub fn guide(kind : TextKind, text : String) -> ReadingGuide {
  let ls = lines_of(text)
  let outline = []
  let mut fenced = false
  for i, line in ls {
    if is_fence(line) {
      fenced = !fenced
    } else if !fenced {
      if heading_of(line) is Some((level, title)) {
        outline.push((level, title, i + 1))
      }
    }
  }
  let first = []
  let last = []
  let errors = []
  if kind is Log {
    let n = ls.length()
    let nfirst = if n < GUIDE_EDGE { n } else { GUIDE_EDGE }
    for i in 0..<nfirst {
      first.push(ls[i])
    }
    let rest = n - nfirst
    let nlast = if rest < GUIDE_EDGE { rest } else { GUIDE_EDGE }
    for i in (n - nlast)..<n {
      last.push(ls[i])
    }
    for i, line in ls {
      if is_error_line(line) {
        errors.push((i + 1, line))
      }
    }
  }
  { chars: text.length(), lines: ls.length(), outline, first, last, errors, }
}

///|
const MAX_RENDERED_ERRORS : Int32 = 20

///|
/// The guide as the text a session reads, naming the file it can read by
/// range.
pub fn render_guide(g : ReadingGuide, path : String) -> String {
  let out = StringBuilder()
  out.write_string(
    "The whole text is in \{path}: \{g.chars} characters, \{g.lines} lines. Read more with read_range(from_line, count).\n",
  )
  if g.outline.length() > 0 {
    out.write_string("Outline:\n")
    for item in g.outline {
      let (level, title, line) = item
      out.write_string("  \{"#".repeat(level)} \{title} (line \{line})\n")
    }
  }
  if g.first.length() > 0 {
    out.write_string("First lines:\n")
    for l in g.first {
      out.write_string("  \{l}\n")
    }
  }
  if g.last.length() > 0 {
    out.write_string("Last lines (line \{g.lines - g.last.length() + 1} on):\n")
    for l in g.last {
      out.write_string("  \{l}\n")
    }
  }
  if g.errors.length() > 0 {
    out.write_string("Lines that report errors:\n")
    let shown = if g.errors.length() < MAX_RENDERED_ERRORS {
      g.errors.length()
    } else {
      MAX_RENDERED_ERRORS
    }
    for i in 0..<shown {
      let (line, text) = g.errors[i]
      out.write_string("  line \{line}: \{text}\n")
    }
    if g.errors.length() > shown {
      out.write_string(
        "  \{g.errors.length() - shown} more error lines are not listed here; they are in the file.\n",
      )
    }
  }
  out.to_string()
}

///|
/// Gives `text` to a session. Within the budget it is inline. Otherwise it is
/// written whole to the sink and the session gets the first lines that fit
/// (cut at a line boundary), the path and the reading guide. Every kind,
/// `PersonWords` included, goes this way and no other.
pub fn[S : Sink] give(
  sink : S,
  budget : Budget,
  name : String,
  kind : TextKind,
  text : String,
) -> Given raise LongTextError {
  if text.length() <= budget.inline_chars {
    return Inline(text~)
  }
  let path = sink.write(name, text)
  let head = StringBuilder()
  let mut used = 0
  for line in lines_of(text) {
    let need = if used == 0 { line.length() } else { line.length() + 1 }
    if used + need > budget.inline_chars {
      break
    }
    if used > 0 {
      head.write_char('\n')
    }
    head.write_string(line)
    used += need
  }
  WrittenToFile(head=head.to_string(), path~, guide=guide(kind, text))
}

///|
/// `count` lines of `text` from the 1-based `from_line`. A count past the end
/// reads to the end; a start outside the text is an error naming the valid
/// range.
pub fn read_range(
  text : String,
  from_line : Int32,
  count : Int32,
) -> String raise LongTextError {
  let ls = lines_of(text)
  if from_line < 1 || from_line > ls.length() || count < 1 {
    raise RangeOutOfBounds(from_line~, count~, lines=ls.length())
  }
  let end = if count < ls.length() - (from_line - 1) {
    from_line - 1 + count
  } else {
    ls.length()
  }
  let out = []
  for i in (from_line - 1)..<end {
    out.push(ls[i])
  }
  out.join("\n")
}
