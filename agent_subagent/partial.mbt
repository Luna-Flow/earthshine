///|
/// What a child that ended without a report had found, from its transcript:
/// the text of its last `save_partial_report` call and its last non-blank
/// assistant text, each cut to `@protocol.PartialTextChars` characters.
/// `None` when it left neither.
pub fn partial_of(
  session : @agent_session.Session,
) -> @protocol.SubagentPartial? {
  let mut saved : String? = None
  let mut last_message : String? = None
  for event in session.events() {
    match event.item() {
      Assistant(message) if !message.is_replay() => {
        if !message.content().is_blank() {
          last_message = Some(message.content())
        }
        for call in message.tool_calls() {
          guard call.name == @protocol.PartialReportTool else { continue }
          let arguments = @json.parse(call.arguments) catch { _ => continue }
          if arguments is { "text": String(text), .. } && !text.is_blank() {
            saved = Some(text)
          }
        }
      }
      Terminal(Finished(answer)) if !answer.is_blank() =>
        last_message = Some(answer)
      _ => ()
    }
  }
  guard saved is Some(_) || last_message is Some(_) else { return None }
  let mut truncated = false
  fn cut(text : String?) -> String? {
    text.map(text => {
      if text.char_length() <= @protocol.PartialTextChars {
        text
      } else {
        truncated = true
        String::from_iter(text.iter().take(@protocol.PartialTextChars))
      }
    })
  }
  let saved = cut(saved)
  let last_message = cut(last_message)
  Some({ saved, last_message, truncated, })
}

///|
/// The partial account of child `session`, read from its transcript; `None`
/// when it has none or the transcript cannot be read.
async fn Launcher::read_partial(
  self : Launcher,
  session : String,
) -> @protocol.SubagentPartial? {
  let transcript = self.store.load(SessionId(session)) catch {
    _ => return None
  }
  partial_of(transcript)
}

///|
/// A subagent's partial account, in words for the model: what it saved, then
/// its last message. Empty when it has none.
pub fn describe_partial(partial : @protocol.SubagentPartial) -> String {
  let text = StringBuilder()
  if partial.saved is Some(saved) {
    text.write_string("partial report it saved (not validated):\n\{saved}\n")
  }
  if partial.last_message is Some(message) {
    text.write_string("its last message:\n\{message}\n")
  }
  if partial.truncated {
    text.write_string(
      "(cut to \{@protocol.PartialTextChars} characters; the whole text is in its session's transcript)\n",
    )
  }
  text.to_string()
}

///|
/// How many steps child `session` has taken so far, counted from its
/// transcript; `None` when it has none yet or it cannot be read.
pub async fn Launcher::steps_taken(self : Launcher, session : String) -> Int32? {
  let transcript = self.store.load(SessionId(session)) catch {
    _ => return None
  }
  Some(
    transcript.events().iter().filter(event => event.is_agent_step()).count(),
  )
}
