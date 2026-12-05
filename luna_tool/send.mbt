// `send`: a message from the session to its counterpart, the person. In an
// ordinary turn the reply already reaches them; in a scheduled turn nothing
// the session writes is sent as a reply, so `send` is how it can still tell
// them something. There is no directory of other sessions yet, so the
// counterpart is the only recipient.
//
// The message lives in the session log: the call carries the text, and the
// result's first line is the confirmation the session reads, followed by the
// message as the person sees it (`sent_message`), so every client shows the
// same words. The event log records that a message was sent (`MessageSent`),
// which is what the per-turn limit of a scheduled turn counts.

///|
/// The one recipient there is: the session's counterpart.
pub const SendRecipient : String = "counterpart"

///|
/// How much of a long message's opening the person sees, when the session
/// wrote no summary for it.
const SendOpeningChars : Int32 = 1200

///|
/// The message as the person sees it, from the content of a successful
/// `send` result: everything after its first line. `None` for content that
/// carries no message.
pub fn sent_message(content : String) -> String? {
  guard content.find("\n") is Some(index) else { return None }
  let message = content[index + 1:].to_owned()
  if message.is_blank() {
    None
  } else {
    Some(message)
  }
}

///|
/// The session's directory: where its event log is.
fn session_dir(journal : String) -> String {
  match journal.rev_find("/") {
    Some(i) => journal[:i].to_owned()
    None => "."
  }
}

///|
/// The opening of `text` that fits `limit` characters, cut at a line
/// boundary where one is near, and marked as cut.
fn opening(text : String, limit : Int32) -> String {
  let kept = StringBuilder()
  let mut count = 0
  for line in text.split("\n") {
    let line = line.to_owned()
    if count > 0 && count + line.length() + 1 > limit {
      break
    }
    if count + line.length() > limit {
      // One line longer than the limit: cut it on a character boundary.
      for ch in line {
        if count >= limit {
          break
        }
        kept.write_char(ch)
        count += 1
      }
      break
    }
    if count > 0 {
      kept.write_char('\n')
      count += 1
    }
    kept.write_string(line)
    count += line.length()
  }
  kept.to_string().trim_end().to_owned() + "\n…"
}

///|
fn Luna::send_tool(self : Luna) -> @agent_tool.AgentToolDefinition {
  let limit = self.scheduled_limits.send_limit
  let inline = @longtext.Budget::default().inline_chars
  AgentToolDefinition(
    name="send",
    description="You send a message to your counterpart, the person you work with. Next, it is stored in this session and shown to them as a message from you, and your event log records that you sent it. You are not told whether they read it, and no answer is owed. In an ordinary turn your reply already reaches them, so this is mainly for a scheduled turn, whose words are not sent as a reply; it is not expected in any turn, and not sending is fine. There is no directory of other sessions yet, so leave to out or set it to \"counterpart\". A scheduled turn sends at most \{limit} messages. A text longer than \{inline} characters is written whole to a file in the session directory, and they see your summary, or its opening lines, with the file's path.",
    schema=JsonSchema({
      "type": "object",
      "properties": {
        "text": {
          "type": "string",
          "description": "The message, as you want them to read it.",
        },
        "to": {
          "type": "string",
          "description": "Who receives it. Only \"counterpart\" exists; leave it out for the same.",
        },
        "summary": {
          "type": "string",
          "description": "For a text longer than \{inline} characters: a few lines they see with the path of the file that holds it whole.",
        },
      },
      "required": ["text"],
    }),
    execute=Async(arguments => {
      match arguments {
        { "to": String(to), .. } =>
          if !to.is_blank() && to.trim().to_owned() != SendRecipient {
            return refuse(
              "There is no directory of other sessions yet, so send reaches only your counterpart, the person you work with.",
              "Leave to out, or set it to \"counterpart\".",
            )
          }
        { "to": Null, .. } => ()
        { "to": _, .. } =>
          return refuse(
            "to names who receives the message, as text.", "Leave to out, or set it to \"counterpart\".",
          )
        _ => ()
      }
      guard arguments is { "text": String(text), .. } && !text.is_blank() else {
        return refuse(
          "send needs some text: an empty message is not sent.", "Call send with {\"text\": \"...\"}.",
        )
      }
      if self.view.has_left() {
        return refuse(
          "You have left, so you do not take turns for your counterpart and nothing was sent.",
          "Call rejoin first if you choose to take turns for them again.",
        )
      }
      if self.view.scheduled_running &&
        self.view.sent_in_scheduled_turn >= limit {
        return refuse(
          "You have sent \{limit} messages in this scheduled turn, the most one scheduled turn sends; this one was not sent.",
          "It can wait for a later turn, or go into your work log with log.",
        )
      }
      if text.length() <= inline {
        self.record(
          MessageSent(
            at=self.now(),
            to=SendRecipient,
            chars=text.length(),
            file=None,
          ),
        )
        return @agent_tool.respond(
          "Sent to the person you work with; you are not told whether they read it. What they see follows.\n\{text}",
          brief="sent",
        )
      }
      let summary = match arguments {
        { "summary": String(summary), .. } if !summary.is_blank() =>
          Some(summary.trim().to_owned())
        _ => None
      }
      let dir = session_dir(self.path) + "/messages"
      let path = "\{dir}/sent-\{self.view.messages_sent + 1}.md"
      @fs.mkdir(dir, recursive=true, allow_existing=true) catch {
        error =>
          return refuse(
            "The text could not be written to a file, so nothing was sent: \{error}",
            "Nothing was lost on your side; try again, or send a shorter text.",
          )
      }
      @fs.write_text(path, text) catch {
        error =>
          return refuse(
            "The text could not be written to a file, so nothing was sent: \{error}",
            "Nothing was lost on your side; try again, or send a shorter text.",
          )
      }
      let guide = @longtext.guide(Prose, text)
      let head = match summary {
        Some(summary) => summary
        None => opening(text, SendOpeningChars)
      }
      let shown = "\{head}\n\nThe whole message, \{guide.chars} characters in \{guide.lines} lines, is in `\{path}`."
      self.record(
        MessageSent(
          at=self.now(),
          to=SendRecipient,
          chars=text.length(),
          file=Some(path),
        ),
      )
      let what = if summary is Some(_) {
        "your summary"
      } else {
        "its opening lines, as you wrote no summary,"
      }
      @agent_tool.respond(
        "Sent to the person you work with. The text is stored whole in \{path}, and they see \{what} with that path; you are not told whether they read it. What they see follows.\n\{shown}",
        brief="sent",
      )
    }),
  )
}
