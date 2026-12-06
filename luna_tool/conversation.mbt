///|
/// How many characters one page of original turns read back with
/// `read_memory` holds.
const TurnsPageSize = 6000

///|
/// How many events one page of `search_journal` lists.
const HitsPerPage = 10

///|
/// How many characters of an event `search_journal` shows around the first
/// word it matched, before and after.
const ExcerptBefore = 60

///|
const ExcerptAfter = 140

///|
/// The tools whose calls and results only echo the conversation back:
/// reading them again would repeat what is already found.
fn echoes_conversation(name : String) -> Bool {
  name is ("search_journal" | "read_memory")
}

///|
/// The retractions of a session, read once: an event is retracted when a
/// retraction appended after it covers it (see
/// `@agent_session.Session::is_retracted`).
priv struct Retractions(Array[(Int32, Int32, Int32)])

///|
fn Retractions::of(session : @agent_session.Session) -> Retractions {
  let ranges = []
  for event in session.events() {
    if event.item() is Retraction(r) {
      ranges.push((event.sequence(), r.from_sequence(), r.to_sequence()))
    }
  }
  Retractions(ranges)
}

///|
fn Retractions::covers(self : Retractions, sequence : Int32) -> Bool {
  self.0.any(r => r.0 > sequence && r.1 <= sequence && sequence <= r.2)
}

///|
/// One part of an event as plain text: who said it, and what was said.
priv struct Part {
  who : String
  body : String
}

///|
/// The parts of one event of the conversation: messages, the session's tool
/// calls with their arguments, and tool results. Runtime notices, reasoning
/// and the other events have none, and neither do the calls and results of
/// the tools that echo the conversation.
fn event_parts(event : @agent_session.SessionEvent) -> Array[Part] {
  let parts : Array[Part] = []
  match event.item() {
    User(message) => {
      let who = if message.submission_id() is Some(_) ||
        message.delivery() is Some(_) {
        "your counterpart"
      } else {
        "the engine"
      }
      parts.push({ who, body: message.content().text(), })
    }
    Assistant(message) => {
      if !message.content().is_blank() {
        parts.push({ who: "you", body: message.content(), })
      }
      for call in message.tool_calls() {
        if !echoes_conversation(call.name) {
          parts.push({ who: "you called \{call.name}", body: call.arguments, })
        }
      }
    }
    Tool(result) if !echoes_conversation(result.tool_name()) => {
      let what = if result.is_error() { "failed" } else { "returned" }
      parts.push({
        who: "\{result.tool_name()} \{what}",
        body: result.content().text(),
      })
    }
    _ => ()
  }
  parts
}

///|
/// The label of a part: who, the event and, when it is known, its time.
fn label(event : @agent_session.SessionEvent, who : String) -> String {
  let when = if event.unix_ms() > 0L {
    ", \{@regolith.format_instant({ ms: event.unix_ms() })}"
  } else {
    ""
  }
  "[\{who}, event \{event.sequence()}\{when}]"
}

///|
/// The original text of the events in `range` that are not retracted, in
/// order, each part under its label.
fn turns_text(
  session : @agent_session.Session,
  range : @regolith.SeqRange,
) -> String {
  let retractions = Retractions::of(session)
  let parts : Array[String] = []
  for event in session.events() {
    let sequence = event.sequence()
    if sequence < range.from_seq ||
      sequence > range.to_seq ||
      retractions.covers(sequence) {
      continue
    }
    for part in event_parts(event) {
      parts.push("\{label(event, part.who)}\n\{part.body}")
    }
  }
  parts.join("\n\n")
}

///|
/// The words of a journal search: the query split at whitespace, each once,
/// ASCII letters lowercased.
fn query_words(query : String) -> Array[String] {
  let out : Array[String] = []
  let cur = StringBuilder()
  let flush = () => {
    let word = cur.to_string()
    cur.reset()
    if !word.is_empty() && !out.contains(word) {
      out.push(word)
    }
  }
  for c in query {
    if c.is_whitespace() {
      flush()
    } else {
      cur.write_char(c.to_ascii_lowercase())
    }
  }
  flush()
  out
}

///|
fn lower_chars(text : String) -> Array[Char] {
  let out : Array[Char] = []
  for c in text {
    out.push(c.to_ascii_lowercase())
  }
  out
}

///|
/// Where `needle` first occurs in `hay`, by character.
fn find_chars(hay : Array[Char], needle : Array[Char]) -> Int32? {
  if needle.is_empty() || needle.length() > hay.length() {
    return None
  }
  for i in 0..<=(hay.length() - needle.length()) {
    let mut j = 0
    while j < needle.length() && hay[i + j] == needle[j] {
      j += 1
    }
    if j == needle.length() {
      return Some(i)
    }
  }
  None
}

///|
/// A short excerpt of `text` around `at` on one line, with `…` where it was
/// cut.
fn excerpt(chars : Array[Char], at : Int32) -> String {
  let from = if at > ExcerptBefore { at - ExcerptBefore } else { 0 }
  let to = if at + ExcerptAfter < chars.length() {
    at + ExcerptAfter
  } else {
    chars.length()
  }
  let sb = StringBuilder()
  if from > 0 {
    sb.write_string("…")
  }
  let mut space = false
  for i in from..<to {
    let c = chars[i]
    if c.is_whitespace() {
      if !space {
        sb.write_char(' ')
      }
      space = true
    } else {
      sb.write_char(c)
      space = false
    }
  }
  if to < chars.length() {
    sb.write_string("…")
  }
  sb.to_string().trim().to_owned()
}

///|
/// The events of `session` whose text contains every one of `words`
/// (lowercase), oldest first, each as its label and a short excerpt around
/// the first match. Retracted events are not searched.
fn search_events(
  session : @agent_session.Session,
  words : Array[String],
) -> Array[String] {
  let needles = words.map(w => lower_chars(w))
  let retractions = Retractions::of(session)
  let hits : Array[String] = []
  for event in session.events() {
    if retractions.covers(event.sequence()) {
      continue
    }
    let parts = event_parts(event).map(part => {
      let chars : Array[Char] = []
      for c in part.body {
        chars.push(c)
      }
      (part.who, chars, chars.map(c => c.to_ascii_lowercase()))
    })
    // Every word somewhere in the event; the excerpt is taken around the
    // first word's first match.
    let found = needles.all(needle => {
      parts.any(p => find_chars(p.2, needle) is Some(_))
    })
    if !found {
      continue
    }
    for p in parts {
      if find_chars(p.2, needles[0]) is Some(at) {
        hits.push("\{label(event, p.0)} \{excerpt(p.1, at)}")
        break
      }
    }
  }
  hits
}

///|
/// A journal search's answer: page `page` (from 1) of the events matching
/// `query`. `Err` when the query has no words or the page does not exist.
fn PersonalMemory::search_journal(
  self : PersonalMemory,
  query : String,
  page : Int32,
) -> Result[String, String] {
  let words = query_words(query)
  if words.is_empty() {
    return Err("search_journal needs at least one word to look for.")
  }
  let hits = search_events((self.session)(), words)
  let quoted = words.map(w => "\"\{w}\"").join(", ")
  if hits.is_empty() {
    return Ok(
      "No event of your conversation contains all of \{quoted}. Only exact words are found, without regard to case; another word may find it.",
    )
  }
  let pages = (hits.length() + HitsPerPage - 1) / HitsPerPage
  if page < 1 || page > pages {
    return Err(
      "There is no page \{page}: the \{hits.length()} matching events fill \{pages} page(s).",
    )
  }
  let from = (page - 1) * HitsPerPage
  let to = if from + HitsPerPage < hits.length() {
    from + HitsPerPage
  } else {
    hits.length()
  }
  let lines = [
    "\{hits.length()} event(s) of your conversation contain all of \{quoted}, oldest first. Page \{page} of \{pages}:",
  ]
  for hit in hits[from:to] {
    lines.push(hit)
  }
  if page < pages {
    lines.push(
      "The next page: search_journal with {\"query\": \{Json::string(query).stringify()}, \"page\": \{page + 1}}.",
    )
  }
  Ok(lines.join("\n\n"))
}

///|
fn PersonalMemory::search_journal_tool(
  self : PersonalMemory,
) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="search_journal",
    description="You search your own past conversation, all of it, for exact words: the messages, what you wrote, the tools you called and what they returned. It is effortful, like looking something up in an old notebook rather than remembering it. Next, every event that contains all of the words, without regard to case, is listed by time, oldest first, with its event number, its time and a short excerpt, a page at a time; nothing is ranked or summarised, and no match is a normal answer. Retracted parts are not searched. Your counterpart's earthshine views show neither this call nor its answer.",
    schema=JsonSchema({
      "type": "object",
      "properties": {
        "query": {
          "type": "string",
          "description": "The words to look for, separated by spaces; an event must contain all of them.",
        },
        "page": {
          "type": "integer",
          "description": "Which page of matches, from 1. Defaults to 1.",
        },
      },
      "required": ["query"],
    }),
    hidden_from_counterpart=true,
    execute=Async(arguments => {
      guard optional_text(arguments, "query") is Some(query) else {
        return refuse(
          "search_journal needs a query.", "Call search_journal with {\"query\": \"...\"}.",
        )
      }
      match self.search_journal(query, page_argument(arguments)) {
        Ok(text) => @agent_tool.respond(text, brief="journal searched")
        Err(message) => @agent_tool.respond(message, is_error=true)
      }
    }),
  )
}

///|
/// The `page` argument of a paged tool, from 1; 1 when absent.
fn page_argument(arguments : Json) -> Int32 {
  match arguments {
    { "page": Number(n, ..), .. } => n.to_int()
    _ => 1
  }
}
