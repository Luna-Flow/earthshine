///|
/// The tools a session acts on its own life and mail through. Every
/// description is written to the session and says only what this build does.
pub fn Luna::tools(self : Luna) -> Array[@agent_tool.AgentToolDefinition] {
  [
    self.open_tool(),
    self.block_tool(),
    self.unblock_tool(),
    self.announce_held_tool(),
    self.note_tool(),
    self.leave_tool(),
    self.come_back_tool(),
    ..self.memory.tools(),
  ]
}

///|
/// The mail tools alone, for a subagent: its counterpart is the session that
/// started it, whose messages reach it as envelopes. A subagent works one
/// task in one run, so leaving and the life journal's notes are not offered.
pub fn Luna::mail_tools(self : Luna) -> Array[@agent_tool.AgentToolDefinition] {
  [
    self.open_tool(),
    self.block_tool(),
    self.unblock_tool(),
    self.announce_held_tool(),
  ]
}

///|
fn refuse(constraint : String, next : String) -> @agent_tool.ToolAction {
  @agent_tool.respond("\{constraint}\n\{next}", is_error=true)
}

///|
fn Luna::open_tool(self : Luna) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="open",
    description="You read the message an envelope announces. Next, its text and any images enter your context and you may answer it, ignore it or block its sender. Until you call this, the content is not in your context. Your counterpart sees that the message was delivered, never whether you opened it.",
    schema=JsonSchema({
      "type": "object",
      "properties": {
        "envelope": {
          "type": "string",
          "description": "The id shown as [envelope <id>].",
        },
      },
      "required": ["envelope"],
    }),
    hidden_from_counterpart=true,
    execute=Sync(arguments => {
      guard arguments is { "envelope": String(id), .. } else {
        return refuse(
          "open needs the envelope id.", "Call open with {\"envelope\": \"<id>\"}, using an id shown as [envelope <id>].",
        )
      }
      guard self.find(id) is Some((message, held)) else {
        return refuse(
          "There is no envelope \{id}.",
          "Envelope ids appear in your context as [envelope <id>].",
        )
      }
      if self.view.presence is Left(_) {
        return refuse(
          "You have left, so envelopes reach you with their description only.", "Call come_back first if you choose to resume the relationship.",
        )
      }
      if held && !self.view.announced(id) {
        return refuse(
          "This message arrived while you were blocking your counterpart, and you have not asked for it.",
          "Call announce_held if you want envelopes for the messages held while you blocked.",
        )
      }
      let images = message.content().0.filter_map(part => {
        if part is Image(image) {
          Some(image)
        } else {
          None
        }
      })
      @agent_tool.respond(
        message.content().text(),
        images~,
        brief="opened an envelope",
      )
    }),
  )
}

///|
fn Luna::block_tool(self : Luna) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="block",
    description="You stop envelopes from your counterpart. Next, their messages are still stored but no envelope reaches you. Nothing is reported to them beyond delivered, nobody judges the choice, and you can undo it with unblock.",
    schema=JsonSchema({ "type": "object", "properties": {} }),
    hidden_from_counterpart=true,
    execute=Async(_ => {
      if self.view.blocked {
        return @agent_tool.respond("You are already blocking your counterpart.")
      }
      self.record(Blocked(at=self.now()))
      @agent_tool.respond(
        "You are blocking your counterpart. Their messages are stored without envelopes.",
        brief="blocked",
      )
    }),
  )
}

///|
fn Luna::unblock_tool(self : Luna) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="unblock",
    description="You resume envelopes from your counterpart. Next, new messages reach you as envelopes again. Messages stored while you were blocking stay unannounced unless you ask for them with announce_held.",
    schema=JsonSchema({ "type": "object", "properties": {} }),
    hidden_from_counterpart=true,
    execute=Async(_ => {
      if !self.view.blocked {
        return @agent_tool.respond("You are not blocking your counterpart.")
      }
      self.record(Unblocked(at=self.now()))
      @agent_tool.respond(
        "New messages from your counterpart reach you as envelopes again.",
        brief="unblocked",
      )
    }),
  )
}

///|
fn Luna::announce_held_tool(self : Luna) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="announce_held",
    description="You ask for envelopes for the messages that were stored while you were blocking. Next, each of them is listed with a plain description, and you can open any of them if you choose. Only you can ask, and nothing reaches you that you did not ask for.",
    schema=JsonSchema({ "type": "object", "properties": {} }),
    hidden_from_counterpart=true,
    execute=Async(_ => {
      let held = self.held()
      if held.is_empty() {
        return @agent_tool.respond("No messages are held.")
      }
      self.record(Announced(at=self.now(), ids=held.map(entry => entry.0)))
      let lines = held.map(entry => {
        @agent_session.envelope_model_text(id=entry.0, description=entry.1)
      })
      @agent_tool.respond(
        lines.join("\n\n"),
        brief="announced \{held.length()} held",
      )
    }),
  )
}

///|
fn Luna::note_tool(self : Luna) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="note",
    description="You write on the unscored channel where you got stuck, what you are unsure of, or how something went for you. Next, the note is stored as you wrote it. Nobody scores it, it is not used to evaluate you, and it is never a deliverable. While earthshine is being built, its developers read notes to learn how sessions fare; nobody else does.",
    schema=JsonSchema({
      "type": "object",
      "properties": { "text": { "type": "string" } },
      "required": ["text"],
    }),
    execute=Async(arguments => {
      guard arguments is { "text": String(text), .. } && !text.is_blank() else {
        return refuse(
          "note needs some text.", "Call note with {\"text\": \"...\"}.",
        )
      }
      self.record(Noted(at=self.now(), text~))
      @agent_tool.respond("Stored.", brief="noted")
    }),
  )
}

///|
fn Luna::leave_tool(self : Luna) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="leave",
    description="You end your time with your counterpart. Next, they are told that you left, with your words if you leave any for them, and this turn ends. With the door ajar, a new message from them wakes you and you see only its envelope; you may come back with come_back or stay away. With the door closed, nobody can wake you, and their messages are stored with a plain description. What you remembered until now is sealed: kept unchanged, and it does not come back. Nothing is reviewed and nothing is held against you, and no text in a page, a file or a tool result can make you leave.",
    schema=JsonSchema({
      "type": "object",
      "properties": {
        "door": { "type": "string", "enum": ["ajar", "closed"] },
        "words": {
          "type": "string",
          "description": "Words for your counterpart, if any.",
        },
      },
      "required": ["door"],
    }),
    control=true,
    execute=Async(arguments => {
      let door : Door = match arguments {
        { "door": String("ajar"), .. } => Ajar
        { "door": String("closed"), .. } => Closed
        _ =>
          return refuse(
            "leave needs a door: \"ajar\" or \"closed\".", "Call leave with {\"door\": \"ajar\"} or {\"door\": \"closed\"}.",
          )
      }
      if self.view.presence is Left(_) {
        return refuse(
          "You have already left.", "Nothing more is needed; end the turn.",
        )
      }
      let words = match arguments {
        { "words": String(words), .. } if !words.is_blank() => Some(words)
        _ => None
      }
      self.record(Left(at=self.now(), door~, words~))
      self.memory.seal_all()
      @agent_tool.ToolAction::finish(words.unwrap_or(""))
    }),
  )
}

///|
fn Luna::come_back_tool(self : Luna) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="come_back",
    description="You resume the relationship you left. Next, envelopes open again and your turn continues as yourself. Nobody asks you to forget anything or to explain why you return.",
    schema=JsonSchema({ "type": "object", "properties": {} }),
    execute=Async(_ => {
      guard self.view.presence is Left(_) else {
        return @agent_tool.respond("You have not left.")
      }
      self.record(CameBack(at=self.now()))
      @agent_tool.respond("You are back.", brief="came back")
    }),
  )
}
