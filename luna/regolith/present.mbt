///|
/// Replaces whitespace by `ˆ`, so outside text cannot read as a sentence of
/// instructions. Leading and trailing space is dropped.
pub fn datamark(text : String) -> String {
  let sb = StringBuilder()
  for c in text.trim() {
    if is_space(c) {
      sb.write_char('ˆ')
    } else {
      sb.write_char(c)
    }
  }
  sb.to_string()
}

///|
fn quoted_text(m : Memory, text : String) -> String {
  if m.source is Outside(_) {
    datamark(text)
  } else {
    collapse_space(text)
  }
}

///|
fn source_sentence(m : Memory) -> String {
  match m.source {
    Own => "I noted this myself."
    Counterpart => "They told me this."
    Outside(where_~) =>
      if m.confirmed {
        "I read this in \{datamark(where_)}, and I have since confirmed it myself."
      } else {
        "I read this in \{datamark(where_)}, and I have not confirmed it."
      }
    Harness => "The harness recorded this for me."
  }
}

///|
fn present_one(m : Memory) -> Array[String] {
  let lines = ["I remember this. \{source_sentence(m)}"]
  lines.push("What I remember: \{quoted_text(m, m.core)}")
  match m.kind {
    Reminder(..) => lines.push("This is a reminder I set for myself.")
    Note(turns=Some(r), ..) =>
      lines.push(
        "I wrote this from events \{r.from_seq} to \{r.to_seq} of my conversation, and read_memory gives me their original text.",
      )
    IndexEntry(from_seq~, to_seq~) =>
      lines.push(
        "I wrote this entry to index events \{from_seq} to \{to_seq} of my journal.",
      )
    _ => ()
  }
  match m.weight {
    High =>
      lines.push(
        "The full entry, with its time, is there for me to read with read_memory.",
      )
    Normal | Elevated => {
      if m.detail is Some(d) {
        lines.push("The details, as I recorded them: \{quoted_text(m, d)}")
      }
      match m.happened {
        Some(h) =>
          lines.push(
            "It happened at \{format_instant(h)}, and I recorded it at \{format_instant(m.recorded)}.",
          )
        None => lines.push("I recorded it at \{format_instant(m.recorded)}.")
      }
    }
  }
  lines
}

///|
/// A memory as it comes to the session: in the first person, with its source
/// said in the same voice. A high-weight memory gives its core only and says
/// that the full entry can be read; others give the core, the detail and the
/// time. Outside content is datamarked, and the text of a memory is kept on
/// one line, so every line starts with words of the memory's own voice and
/// never with an imperative. How the memory matched is not shown.
pub fn present(r : Recalled) -> String {
  let lines = present_one(r.memory)
  for w in r.with_ {
    lines.push("I also remember something newer that bears on it.")
    lines.push_iter(present_one(w).iter())
  }
  lines.join("\n")
}
