///|
/// The retraction whose range starts at `from` and that is not itself taken
/// back by a later one: the one whose line the session sees.
fn standing_retraction(
  session : @agent_session.Session,
  from : Int32,
) -> @agent_session.SessionRetraction? {
  for event in session.events() {
    if event.item() is Retraction(retraction) &&
      retraction.from_sequence() == from &&
      !session.is_retracted(event.sequence()) {
      return Some(retraction)
    }
  }
  None
}

///|
/// A retracted part of the conversation as the session reads it back: what
/// its counterpart wrote, what it answered, and the tools it called. Tool
/// output and runtime notices are left out; the counterpart's images are
/// returned beside the text.
fn retracted_text(
  session : @agent_session.Session,
  retraction : @agent_session.SessionRetraction,
) -> (String, Array[@openseek_protocol.Image]) {
  let lines : Array[String] = []
  let images : Array[@openseek_protocol.Image] = []
  for event in session.events() {
    let sequence = event.sequence()
    if sequence < retraction.from_sequence() ||
      sequence > retraction.to_sequence() {
      continue
    }
    match event.item() {
      User(message) => {
        lines.push("[your counterpart, event \{sequence}]")
        lines.push(message.content().text())
        for part in message.content().0 {
          if part is Image(image) {
            images.push(image)
          }
        }
      }
      Assistant(message) => {
        if !message.content().is_blank() {
          lines.push("[you, event \{sequence}]")
          lines.push(message.content())
        }
        for call in message.tool_calls() {
          lines.push("[you called \{call.name}, event \{sequence}]")
        }
      }
      Retraction(inner) =>
        lines.push(
          "[an earlier retraction of events \{inner.from_sequence()}..\{inner.to_sequence()}]",
        )
      Tool(_)
      | Runtime(_)
      | Summary(_)
      | WindowMove(_)
      | Terminal(_)
      | QuestionRequested(_)
      | QuestionResolved(_) => ()
    }
  }
  (lines.join("\n"), images)
}

///|
fn Luna::read_retracted_tool(self : Luna) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="read_retracted",
    description="You ask to read a part of the conversation your counterpart retracted, shown in your context as [retracted events <from>..<to>: ...]. Next, your counterpart is asked whether you may; only if they agree, what they wrote there and what you answered enter your context. Asking is an ordinary thing to do, and so is their refusal; nothing is held against either of you.",
    schema=JsonSchema({
      "type": "object",
      "properties": {
        "from": {
          "type": "integer",
          "description": "The first event of the retracted part, the <from> in [retracted events <from>..<to>: ...].",
        },
      },
      "required": ["from"],
    }),
    can_request_approval=true,
    hidden_from_counterpart=true,
    execute=Async(arguments => {
      guard arguments is { "from": Number(from, ..), .. } else {
        return refuse(
          "read_retracted needs the first event of the retracted part.", "Call read_retracted with {\"from\": <from>}, using the <from> shown as [retracted events <from>..<to>: ...].",
        )
      }
      let session = (self.session)()
      guard standing_retraction(session, from.to_int()) is Some(retraction) else {
        return refuse(
          "No retracted part starts at event \{from.to_int()}.",
          "Retracted parts appear in your context as [retracted events <from>..<to>: ...].",
        )
      }
      guard self.consent is Some(consent) else {
        return refuse(
          "Nobody can be asked for consent here, so the retracted part stays closed.",
          "Carry on without it.",
        )
      }
      let (text, images) = retracted_text(session, retraction)
      match
        (consent.0)(
          "The session asks to read the part of the conversation you retracted (events \{retraction.from_sequence()}..\{retraction.to_sequence()}).",
          text,
        ) {
        Some(true) =>
          @agent_tool.respond(text, images~, brief="read a retracted part")
        Some(false) =>
          @agent_tool.respond(
            "Your counterpart chose not to show you this part. It stays closed.",
            brief="retracted part stays closed",
          )
        None =>
          @agent_tool.respond(
            "Nobody answered, so the retracted part stays closed. You may ask again later.",
            brief="retracted part stays closed",
          )
      }
    }),
  )
}
