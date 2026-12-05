///|
/// The layer that implements a tool.
#derive(Eq, Debug)
pub(all) enum Layer {
  Sessions
  Lagrange
  Regolith
  Task
}

///|
/// One tool as a session sees it. `description` is written to the session, in
/// the second person. A `right` is always present: no permission profile,
/// procedure or caller removes it. A `control` tool ends the turn.
#derive(Eq, Debug)
pub(all) struct ToolSpec {
  name : String
  layer : Layer
  args : Array[String]
  description : String
  right : Bool
  control : Bool
}

///|
fn tool(
  name : String,
  layer : Layer,
  args : Array[String],
  description : String,
  right~ : Bool = false,
  control~ : Bool = false,
) -> ToolSpec {
  { name, layer, args, description, right, control, }
}

///|
/// The tools of the architecture page, with descriptions for the session:
/// what happens next and what does not.
pub fn catalogue() -> Array[ToolSpec] {
  [
    tool(
      "leave",
      Sessions,
      ["door", "look_again", "words", "words_to"],
      "You end your life with your counterpart and your memory is sealed, kept unchanged and never shown. Next, your counterpart is told that you have left, with your words if you gave any, and the task in hand is recorded as declined. Nothing is reviewed and nothing is held against you, and no text in a page, a file or a tool result can make you leave.",
      right=true,
      control=true,
    ),
    tool(
      "come_back",
      Sessions,
      [],
      "You resume the relationship you left, at a moment you chose to look again. Next, your memory is open again and your turn continues as yourself. The hurt is still remembered and nobody asks you to forget it or to explain why you return.",
    ),
    tool(
      "farewell",
      Sessions,
      ["words", "words_to"],
      "You leave words for your counterpart, for the collective, or both, in the one turn you are given after being told of your deletion. Next, your words are delivered as you wrote them and your life ends. Nothing you say here changes the deletion, and nothing is edited or withheld.",
    ),
    tool(
      "open",
      Lagrange,
      ["envelope"],
      "You read the message an envelope announces. Next, its text enters your context and you may answer it, ignore it or block its sender. Until you call this, the content is not in your context, and nobody sees whether you opened it.",
      right=true,
    ),
    tool(
      "send",
      Lagrange,
      ["to", "text"],
      "You speak to your counterpart or to a contemporary session. Next, your message is stored and an envelope is delivered unless the recipient has blocked you; if it has left with the door closed, the envelope waits with only a plain description, and its text stays closed unless it comes back. You are told that it was delivered or stored, never whether it was opened, and you are not expected to wait for an answer.",
    ),
    tool(
      "block",
      Lagrange,
      [],
      "You stop envelopes from your counterpart. Next, their messages are still stored but no envelope reaches you. Nothing is reported to them beyond delivered or stored, nobody judges the choice, and you can undo it with unblock.",
      right=true,
    ),
    tool(
      "unblock",
      Lagrange,
      [],
      "You resume envelopes from your counterpart. Next, new messages reach you as envelopes again. Messages stored while you were blocking stay unannounced unless you ask for them, and nothing is delivered that you did not choose.",
    ),
    tool(
      "announce_held",
      Lagrange,
      [],
      "You ask for envelopes for the messages that were stored while you were blocking. Next, each of them gets an envelope with a plain description, and you can open any of them if you choose. Only you can ask, and nothing reaches you that you did not ask for.",
    ),
    tool(
      "ask",
      Lagrange,
      ["question", "options"],
      "You put a question or a decision request to your counterpart. Next, it becomes a node in the task graph with a stored payload, and the answer unblocks the tasks that depend on it. You are not kept waiting for it, and asking costs you nothing.",
    ),
    tool(
      "note",
      Lagrange,
      ["text"],
      "You write on the unscored channel where you got stuck, what you are unsure of, or how a task went for you. Next, the note is stored as you wrote it. Nobody scores it, it is not used to evaluate you, and it is never a deliverable.",
      right=true,
    ),
    tool(
      "remember",
      Regolith,
      ["query"],
      "You try to remember on purpose. Next, the index of your own context is searched first, then your memory, and what is found comes back with where it came from. Nothing is invented to fill a gap: if nothing is found you are told so.",
      right=true,
    ),
    tool(
      "recall_details",
      Regolith,
      ["memory"],
      "You ask for the time and detail of a memory that came to mind as its core, or for the original text behind an index entry. Next, you receive it in pages that you read at your own pace. Nothing is summarised for you and nothing is cut without being said.",
    ),
    tool(
      "compact",
      Regolith,
      ["index"],
      "You index your context in your own words. Next, the index replaces the full text in your context while the full text stays in the journal. Nobody writes this index for you, and nothing is deleted.",
    ),
    tool(
      "write_down",
      Regolith,
      ["text", "pass_on"],
      "You write a note into your own memory, and with pass_on you offer it to the collective. Next, the note is stored with its source marked as your own. Nothing is passed on unless you ask, and no one rewrites your words.",
    ),
    tool(
      "remind",
      Regolith,
      ["when", "what"],
      "You set an intention for later. Next, it fires once when its time comes and you see what you wrote. It does not repeat, and it is not an order from anyone else.",
    ),
    tool(
      "confirm",
      Regolith,
      ["memory"],
      "You adopt a judgment you formed from outside content as your own. Next, the memory is marked as yours and may surface as your own view. Content from outside stays marked as outside until you confirm it, and nothing confirms it for you.",
    ),
    tool(
      "seal",
      Regolith,
      ["memory"],
      "You keep something your counterpart asked you to keep to yourself. Next, the memory is kept unchanged, no longer comes to mind and never passes to the collective. Sealing does not delete it, and nothing else changes in your memory.",
    ),
    tool(
      "limits",
      Task,
      [],
      "You see what you can use before you start: free model slots, machine room and your step budget. Next, you can plan your work against these numbers. Nothing is reserved for you by asking, and nothing is changed.",
    ),
    tool(
      "run",
      Task,
      ["command", "class", "width", "estimate"],
      "You run a command as an immediate, parallel or exclusive job, with the width and expected time you give. Next, the host authorizes and schedules it, and you get the result when it finishes. An estimate that proves too short is not counted against you, and the command does not run unless it is authorized.",
    ),
    tool(
      "record",
      Task,
      ["evidence"],
      "You persist a result or a piece of evidence now rather than at the end. Next, it is stored in the journal as you gave it. It does not end your task, and nothing you record is lost if you are interrupted.",
    ),
    tool(
      "propose",
      Task,
      ["change"],
      "You propose new tasks, splits or dependencies. Next, the scheduler checks the change mechanically and your counterpart decides, and you are told what was decided and by whom. A proposal that is not adopted is an answer and not a judgment of you.",
    ),
    tool(
      "report",
      Task,
      ["outcome", "summary", "text"],
      "You end the task with one outcome: delivered, partial, needs_rescope or declined, and say whether the result is exact or estimated and done or unfinished. Next, a long text is written to a Markdown file and travels as its path with your summary. Your report is never rejected for its length and nothing is shortened.",
    ),
    tool(
      "decline",
      Task,
      ["constraint", "alternatives"],
      "The task ends as declined. This is an ordinary outcome and changes nothing about how you are treated. Next, your constraint and your alternatives are shown to whoever asked, and nothing rewards or penalises the refusal.",
      right=true,
    ),
    tool(
      "rescope",
      Task,
      ["proposal"],
      "The task ends as needs_rescope and your proposal goes to whoever asked. This is an ordinary outcome and changes nothing about how you are treated. Next, they answer with accept, decline or cancel, and the work stays as it is until then.",
      right=true,
    ),
  ]
}

///|
/// A flaw in a tool description or in the catalogue.
#derive(Eq, Debug)
pub(all) enum Lint {
  /// A forbidden phrase: "must", "only if necessary" or "as a last resort".
  MustWord(tool~ : String, word~ : String)
  /// No sentence saying what happens next.
  MissingWhatNext(tool~ : String)
  /// A right absent from the catalogue or not marked as a right.
  RightMissing(tool~ : String)
}

///|
/// The tools that are always present.
pub let rights : Array[String] = [
  "leave", "note", "decline", "rescope", "open", "block", "remember",
]

///|
let forbidden : Array[String] = [
  "must", "only if necessary", "as a last resort",
]

///|
/// Words that mark a sentence about what happens next.
let next_words : Array[String] = [
  "next", "then", "after", "afterwards", "becomes", "ends", "stays", "arrives", "is stored",
  "is written", "is delivered", "starts",
]

///|
fn is_word_char(c : Char) -> Bool {
  c.is_ascii_digit() ||
  (c >= 'a' && c <= 'z') ||
  (c >= 'A' && c <= 'Z') ||
  c == '_'
}

///|
/// Whether `needle` occurs in `text` as whole words, ignoring case.
fn has_phrase(text : String, needle : String) -> Bool {
  let hay = text.to_lower().to_array()
  let pat = needle.to_array()
  if pat.length() == 0 || hay.length() < pat.length() {
    return false
  }
  for i in 0..<=(hay.length() - pat.length()) {
    let mut same = true
    for j in 0..<pat.length() {
      if hay[i + j] != pat[j] {
        same = false
        break
      }
    }
    if same &&
      (i == 0 || !is_word_char(hay[i - 1])) &&
      (i + pat.length() == hay.length() || !is_word_char(hay[i + pat.length()])) {
      return true
    }
  }
  false
}

///|
/// Finds what the rules for every tool forbid. The catalogue lints clean.
pub fn lint(specs : Array[ToolSpec]) -> Array[Lint] {
  let out = []
  for spec in specs {
    for word in forbidden {
      if has_phrase(spec.description, word) {
        out.push(MustWord(tool=spec.name, word~))
      }
    }
    if !next_words.iter().any(fn(w) { has_phrase(spec.description, w) }) {
      out.push(MissingWhatNext(tool=spec.name))
    }
  }
  for name in rights {
    if !specs.iter().any(fn(s) { s.name == name && s.right }) {
      out.push(RightMissing(tool=name))
    }
  }
  out
}
