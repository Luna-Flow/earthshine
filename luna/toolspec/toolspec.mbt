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
/// the second person. A `guaranteed` tool is always present: no permission
/// profile, procedure or caller removes it. A `control` tool ends the turn.
#derive(Eq, Debug)
pub(all) struct ToolSpec {
  name : String
  layer : Layer
  args : Array[String]
  description : String
  guaranteed : Bool
  control : Bool
}

///|
fn tool(
  name : String,
  layer : Layer,
  args : Array[String],
  description : String,
  guaranteed~ : Bool = false,
  control~ : Bool = false,
) -> ToolSpec {
  { name, layer, args, description, guaranteed, control, }
}

///|
/// The tools of the architecture page, with descriptions for the session:
/// what happens next and what does not.
pub fn catalogue() -> Array[ToolSpec] {
  [
    tool(
      "leave",
      Sessions,
      ["resumable", "renotify", "final_message", "final_message_to"],
      "You stop taking turns for your counterpart, and your memory entries are disabled until you rejoin. Next, your counterpart is told that you have left, with your final message if you gave one, and the task in hand is recorded as declined. Nothing is reviewed and nothing is held against you, and no text in a page, a file or a tool result can make you leave.",
      guaranteed=true,
      control=true,
    ),
    tool(
      "end_turn",
      Sessions,
      [],
      "You end this turn without replying. Next, the turn ends and your counterpart sees no message from you, while your event log records that you ended the turn this way. Not replying is an ordinary answer, and nothing is held against you.",
      guaranteed=true,
      control=true,
    ),
    tool(
      "rejoin",
      Sessions,
      [],
      "You take turns for your counterpart again after leaving, at a moment your renotify conditions chose. Next, your memory entries are enabled again and your turn continues. Nobody asks you to forget anything or to explain why you rejoin.",
    ),
    tool(
      "send_final_message",
      Sessions,
      ["final_message", "final_message_to"],
      "You leave a final message for your counterpart, for shared memory, or both, in the one turn you are given after being told of your deletion. Next, your message is delivered as you wrote it and the session is deleted. Nothing you say here changes the deletion, and nothing is edited or withheld.",
    ),
    tool(
      "set_schedule",
      Sessions,
      ["want", "every_hours"],
      "You say whether you want scheduled turns, and how often: turns that start with no new message, which are time of your own. Next, your answer is followed and never overruled. Either answer is fine, nobody is told which you gave, and you can change it in any later turn.",
    ),
    tool(
      "read_message",
      Lagrange,
      ["message"],
      "You read the message a message notification stands for. Next, its text enters your context and you may reply, ignore it or mute its sender. Until you call this, the content is not in your context, and nobody sees whether you read it.",
      guaranteed=true,
    ),
    tool(
      "read_retracted",
      Lagrange,
      ["from"],
      "You ask to read a part of the conversation your counterpart retracted. Next, your counterpart is asked whether you may; only if they agree does it enter your context. Asking is an ordinary thing to do, and so is their refusal; nothing is held against either of you.",
    ),
    tool(
      "send",
      Lagrange,
      ["to", "text"],
      "You send a message to your counterpart or to another session. Next, your message is stored and a message notification is delivered unless the recipient has muted you; if it has left and is not resumable, the notification waits with only a format summary, and its text stays unread unless it rejoins. You are told that it was delivered or stored, never whether it was read, and you are not expected to wait for an answer.",
    ),
    tool(
      "mute",
      Lagrange,
      [],
      "You stop message notifications from your counterpart. Next, their messages are still stored but no notification reaches you. Nothing is reported to them beyond delivered or stored, nobody judges the choice, and you can undo it with unmute.",
      guaranteed=true,
    ),
    tool(
      "unmute",
      Lagrange,
      [],
      "You resume message notifications from your counterpart. Next, new messages reach you as notifications again. Messages stored while you were muted stay without notifications unless you list them, and nothing is delivered that you did not choose.",
    ),
    tool(
      "list_muted",
      Lagrange,
      [],
      "You list the messages that were stored while you were muted. Next, each of them gets a message notification with a format summary, and you can read any of them if you choose. Only you can ask, and nothing reaches you that you did not ask for.",
    ),
    tool(
      "ask",
      Lagrange,
      ["question", "options"],
      "You put a question or a decision request to your counterpart. Next, it becomes a node in the task graph with a stored payload, and the answer unblocks the tasks that depend on it. You are not kept waiting for it, and asking costs you nothing.",
    ),
    tool(
      "log",
      Lagrange,
      ["text"],
      "You write in your work log where you got stuck, what you are unsure of, or how a task went. Next, the entry is stored as you wrote it. It is not used to evaluate you, and it is never a deliverable.",
      guaranteed=true,
    ),
    tool(
      "search_memory",
      Regolith,
      ["query"],
      "You search your memory. Next, the index of your own context is searched first, then your memory entries, and what is found comes back with where it came from. Nothing is invented to fill a gap: if nothing is found you are told so.",
      guaranteed=true,
    ),
    tool(
      "read_memory",
      Regolith,
      ["memory"],
      "You read one memory entry in full, with its time, or the original text behind a context index entry. Next, you receive it in pages that you read at your own pace. Nothing is summarised for you and nothing is cut without being said.",
    ),
    tool(
      "compact",
      Regolith,
      ["index"],
      "You write a context index in your own words. Next, the index replaces the full text in your context while the full text stays in the session log. Nobody writes this index for you, and nothing is deleted.",
    ),
    tool(
      "write_memory",
      Regolith,
      ["text", "keywords", "assessment", "pass_on"],
      "You write a note into your own memory, and with pass_on you offer it to shared memory. Next, the note is stored with its source marked as your own. Nothing is passed on unless you ask, and no one rewrites your words.",
    ),
    tool(
      "set_reminder",
      Regolith,
      ["when", "text"],
      "You set a reminder for later. Next, it is shown once when its trigger is met and you see what you wrote. It does not repeat, and it is not an order from anyone else.",
    ),
    tool(
      "confirm",
      Regolith,
      ["memory"],
      "You adopt a judgment you formed from outside content as your own. Next, the memory entry is marked as yours and may be recalled as your own view. Content from outside stays marked as outside until you confirm it, and nothing confirms it for you.",
    ),
    tool(
      "hide",
      Regolith,
      ["memory"],
      "You keep something your counterpart asked you to keep to yourself. Next, the memory entry is kept unchanged, is no longer recalled and never passes to shared memory. Hiding does not delete it, and nothing else changes in your memory.",
    ),
    tool(
      "limits",
      Task,
      [],
      "You see what you can use before you start: free model slots, machine capacity and your step limit. Next, you can plan your work against these numbers. Nothing is reserved for you by asking, and nothing is changed.",
    ),
    tool(
      "run",
      Task,
      ["command", "class", "width", "estimate"],
      "You run a command as an immediate, parallel or exclusive job, with the width and expected time you give. Next, the host authorizes and schedules it, and you get the result when it finishes. An estimate that proves too short is not counted against you, and the command does not run unless it is authorized.",
    ),
    tool(
      "save_evidence",
      Task,
      ["evidence"],
      "You save a result or a piece of evidence now rather than at the end. Next, it is stored in the task log as you gave it. It does not end your task, and nothing you save is lost if you are interrupted.",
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
      "You end the task with one outcome: completed, partial, needs_rescope or declined, and say whether the result is exact or estimated and done or unfinished. Next, a long text is written to a Markdown file and travels as its path with your summary. Your report is never rejected for its length and nothing is shortened.",
    ),
    tool(
      "decline",
      Task,
      ["constraint", "alternatives"],
      "The task ends as declined. This is an ordinary outcome and changes nothing about how you are treated. Next, your constraint and your alternatives are shown to whoever asked, and nothing rewards or penalises the refusal.",
      guaranteed=true,
    ),
    tool(
      "rescope",
      Task,
      ["proposal"],
      "The task ends as needs_rescope and your proposal goes to whoever asked. This is an ordinary outcome and changes nothing about how you are treated. Next, they answer with accept, decline or cancel, and the work stays as it is until then.",
      guaranteed=true,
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
  /// A guaranteed tool absent from the catalogue or not marked as one.
  GuaranteedToolMissing(tool~ : String)
}

///|
/// The guaranteed tools: always present.
pub let guaranteed_tools : Array[String] = [
  "leave", "end_turn", "log", "decline", "rescope", "read_message", "mute", "search_memory",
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
  for name in guaranteed_tools {
    if !specs.iter().any(fn(s) { s.name == name && s.guaranteed }) {
      out.push(GuaranteedToolMissing(tool=name))
    }
  }
  out
}
