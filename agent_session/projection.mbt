///|
fn summary_model_content(summary : SessionSummary) -> String {
  (
    $|[conversation summary]
    $|source_events=\{summary.from_sequence()}..\{summary.to_sequence()}
    $|\{summary.content()}
  )
}

///|
/// The line a model sees in place of a retracted part of the conversation.
pub fn retraction_model_content(retraction : SessionRetraction) -> String {
  "[retracted events \{retraction.from_sequence()}..\{retraction.to_sequence()}: your counterpart took back their message and everything after it. Its content is not in your context. What you did in that part still happened: files you changed and memories you wrote are as they were. read_retracted shows it, if your counterpart agrees.]"
}

///|
/// A status line for a non-finished turn: the bare `label` when `reason` is
/// blank, otherwise the label followed by the reason on its own line.
fn agent_status_message(label : String, reason : String) -> String? {
  if reason.is_blank() {
    Some(label)
  } else {
    Some("\{label}\n\{reason}")
  }
}

///|
fn terminal_model_message(terminal : TurnTerminal) -> String? {
  match terminal {
    Finished(answer) => if answer.is_blank() { None } else { Some(answer) }
    // A context-yield terminal is synthetic run status, not something the
    // assistant said: replaying it would make the model read its own
    // ceiling notice as a prior answer — and, worse, as the "reply" to a
    // steer preserved past the checkpoint, so the steer looks handled.
    // The resumed turn starts from the checkpoint summary and any
    // preserved user input alone. (Raw-log consumers still see the
    // terminal; only the model-facing projection skips it.)
    ContextYield(_) => None
    Aborted(reason) => agent_status_message("[agent aborted]", reason)
    Interrupted(reason) => agent_status_message("[agent interrupted]", reason)
    MaxStepsExhausted =>
      agent_status_message("[agent failed]", MaxStepsExhaustedMessage)
    Failed(reason) => agent_status_message("[agent failed]", reason)
  }
}

///|
fn append_item_message(
  item : SessionItem,
  messages : Array[@deepseek.ChatMessage],
) -> Unit {
  match item {
    QuestionRequested(_) | QuestionResolved(_) | WindowMove(_) => ()
    User(message) =>
      if user_model_parts(message) is Some(parts) {
        messages.push(ChatMessage(User, content=parts))
      }
    Runtime(notice) =>
      messages.push(ChatMessage(User, content=[Text(notice.content())]))
    Summary(summary) =>
      messages.push(
        ChatMessage(User, content=[Text(summary_model_content(summary))]),
      )
    Retraction(retraction) =>
      messages.push(
        ChatMessage(User, content=[Text(retraction_model_content(retraction))]),
      )
    Assistant(message) =>
      messages.push(
        ChatMessage(
          Assistant,
          content=[Text(message.content())],
          tool_calls=message.tool_calls(),
          reasoning_content?=message.reasoning_content(),
        ),
      )
    Tool(result) =>
      messages.push(
        ChatMessage(
          Tool(result.tool_call_id()),
          content=to_deepseek_parts(result.content()),
        ),
      )
    Terminal(terminal) =>
      if terminal_model_message(terminal) is Some(content) {
        // Current final answers are stored as a full Assistant payload before
        // their terminal. The terminal seals the turn but must not replay the
        // same answer a second time.
        if !(messages.last() is Some(last) &&
          last.role is Assistant &&
          last.content.is_text_only() &&
          last.content.text() == content) {
          messages.push(ChatMessage(Assistant, content=[Text(content)]))
        }
      }
  }
}

///|
fn flush_pending_tool_calls(
  pending : Array[@deepseek.ToolCall],
  messages : Array[@deepseek.ChatMessage],
) -> Unit {
  for call in pending {
    messages.push(
      ChatMessage(Tool(call.id), content=[
        Text(
          "error: previous agent process exited before recording a result for tool \{call.name}",
        ),
      ]),
    )
  }
  pending.clear()
}

///|
fn summary_covers_event(summary_event : SessionEvent, sequence : Int32) -> Bool {
  guard summary_event.item() is Summary(summary) else { return false }
  summary_event.sequence() > sequence &&
  summary.from_sequence() <= sequence &&
  sequence <= summary.to_sequence()
}

///|
fn is_covered_by_later_summary(
  event : SessionEvent,
  events : @vector.Vector[SessionEvent],
) -> Bool {
  events
  .iter()
  .any(candidate => summary_covers_event(candidate, event.sequence()))
}

///|
/// Whether a retraction in `events` took back the event `sequence`.
fn is_retracted_in(
  events : @vector.Vector[SessionEvent],
  sequence : Int32,
) -> Bool {
  events.iter().any(candidate => retraction_covers(candidate, sequence))
}

///|
/// Project the durable session log into DeepSeek messages with inline image data URLs.
///
/// The first returned message is always the session's system prompt. Remaining
/// messages are derived from events in log order after applying repair and
/// compaction rules:
///
/// - events covered by a later `Summary` are skipped;
/// - events a later `Retraction` took back are skipped, and the retraction's
///   line is emitted where its range starts;
/// - events before `window_start` left the context and are skipped with no
///   line in their place, except the marker that set the standing goal,
///   which is the present rather than the past;
/// - `User`, `Runtime`, and `Summary` become user-role messages; a summary is
///   emitted where its covered range starts, not where it was appended;
/// - `Assistant` preserves visible content, tool calls, and reasoning content;
/// - `Tool` is emitted only when it answers a pending assistant tool call;
/// - pending tool calls are closed with synthetic tool-error messages before a
///   non-tool event or at the end of projection;
/// - `Terminal(Finished(text))` becomes a final assistant message when `text`
///   is non-blank and the preceding Assistant did not already preserve the
///   same final answer;
/// - `Terminal(ContextYield(_))` is skipped: it is run status, not an answer;
/// - `Terminal(Aborted|Interrupted|MaxStepsExhausted|Failed)` becomes an
///   assistant status message, preserving any non-blank reason.
///
/// This method is a read-only projection. It never mutates the session and never
/// removes durable events.
pub fn Session::chat_messages(self : Session) -> Array[@deepseek.ChatMessage] {
  let messages : Array[@deepseek.ChatMessage] = [
    ChatMessage(System, content=[Text(self.system_prompt())]),
  ]
  let pending_tool_calls : Array[@deepseek.ToolCall] = []
  let events = self.events()
  let window_start = self.window_start()
  let goal_marker = self.current_goal().map(goal => goal.set_sequence())
  for event in events {
    if event.sequence() < window_start {
      if goal_marker == Some(event.sequence()) &&
        !is_covered_by_later_summary(event, events) &&
        !is_retracted_in(events, event.sequence()) {
        append_item_message(event.item(), messages)
      }
      continue
    }
    // A surviving summary stands in for the events it covers, so its text is
    // emitted where the covered range starts — not where the summary event
    // was appended, which can be after uncovered later events (a stage-one
    // auto-compaction lands after the active turn's task and must not read
    // as newer input than that task).
    for candidate in events {
      if candidate.item() is Summary(summary) &&
        summary.from_sequence() == event.sequence() &&
        !is_covered_by_later_summary(candidate, events) {
        flush_pending_tool_calls(pending_tool_calls, messages)
        append_item_message(candidate.item(), messages)
      }
    }
    // A retraction that is not itself retracted stands in for its range at
    // the range's start, as a summary does.
    for candidate in events {
      if candidate.item() is Retraction(retraction) &&
        retraction.from_sequence() == event.sequence() &&
        !is_retracted_in(events, candidate.sequence()) &&
        !is_covered_by_later_summary(candidate, events) {
        flush_pending_tool_calls(pending_tool_calls, messages)
        append_item_message(candidate.item(), messages)
      }
    }
    if is_covered_by_later_summary(event, events) ||
      is_retracted_in(events, event.sequence()) {
      continue
    }
    match event.item() {
      // Already emitted at the start of its covered range.
      Summary(_)
      | Retraction(_)
      | WindowMove(_)
      | QuestionRequested(_)
      | QuestionResolved(_) => ()
      Assistant(message) => {
        flush_pending_tool_calls(pending_tool_calls, messages)
        append_item_message(Assistant(message), messages)
        pending_tool_calls.append(message.tool_calls())
      }
      Tool(result) =>
        if pending_tool_calls.search_by(call => call.id == result.tool_call_id())
          is Some(index) {
          ignore(pending_tool_calls.remove(index))
          append_item_message(Tool(result), messages)
        }
      User(message) => {
        flush_pending_tool_calls(pending_tool_calls, messages)
        let previous = previous_person_message_ms(events, event.sequence())
        if user_model_parts_at(message, event.unix_ms(), previous~)
          is Some(parts) {
          messages.push(ChatMessage(User, content=parts))
        }
      }
      item => {
        flush_pending_tool_calls(pending_tool_calls, messages)
        append_item_message(item, messages)
      }
    }
  }
  flush_pending_tool_calls(pending_tool_calls, messages)
  messages
}

///|
/// The model-facing parts of the session's last item when it is a user
/// message, stamped as `chat_messages` stamps it, so a message added during
/// a turn reads the same as when the whole log is projected again.
pub fn Session::last_user_model_parts(
  self : Session,
) -> Array[@deepseek.ContentPart]? {
  let events = self.events()
  guard events.length() > 0 else { return None }
  let event = events[events.length() - 1]
  guard event.item() is User(message) else { return None }
  user_model_parts_at(
    message,
    event.unix_ms(),
    previous=previous_person_message_ms(events, event.sequence()),
  )
}

///|
/// Whether a user item is something the person said, rather than the input
/// a scheduled turn starts with, which is the session's own time.
fn is_person_message(message : UserMessage) -> Bool {
  !(message.content().0 is [Text(text), ..] &&
  text.has_prefix(@protocol.ScheduledTurnMarker))
}

///|
/// When the person last spoke before the event `sequence`, in unix
/// milliseconds; `None` when they had not, or no earlier message has a time.
fn previous_person_message_ms(
  events : @vector.Vector[SessionEvent],
  sequence : Int32,
) -> Int64? {
  let mut previous : Int64? = None
  for event in events {
    if event.sequence() >= sequence {
      break
    }
    if event.item() is User(message) &&
      is_person_message(message) &&
      event.unix_ms() > 0L {
      previous = Some(event.unix_ms())
    }
  }
  previous
}

///|
/// A span of milliseconds in words: minutes under two hours, then hours and
/// minutes, then days and hours.
fn elapsed_words(ms : Int64) -> String {
  let minutes = ms / 60000L
  if minutes < 1L {
    "under a minute"
  } else if minutes < 120L {
    "\{minutes} min"
  } else if minutes < 48L * 60L {
    let rest = minutes % 60L
    if rest == 0L {
      "\{minutes / 60L} h"
    } else {
      "\{minutes / 60L} h \{rest} min"
    }
  } else {
    let hours = minutes / 60L % 24L
    if hours == 0L {
      "\{minutes / 1440L} d"
    } else {
      "\{minutes / 1440L} d \{hours} h"
    }
  }
}

///|
/// `unix_ms` as the machine's local time to the minute, with its offset (UTC
/// when the zone is unknown): `2026-12-06 10:56 +08:00`. `None` when the
/// instant cannot be represented.
pub fn local_time(unix_ms : Int64) -> String? {
  let seconds = unix_ms / 1000L
  let time = @time.unix(seconds, zone=@time.local_zone()) catch {
    _ => @time.unix(seconds) catch { _ => return None }
  }
  fn pad2(value : Int32) -> String {
    value.to_string().pad_start(2, '0')
  }

  let offset = time.offset().to_string()
  let offset = if offset == "Z" { "UTC" } else { offset }
  Some(
    "\{time.year()}-\{pad2(time.month())}-\{pad2(time.day())} \{pad2(time.hour())}:\{pad2(time.minute())} \{offset}",
  )
}

///|
/// The line above a person's message saying when they sent it, in
/// `local_time`'s words, and how long after their previous message:
/// `[sent 2026-12-06 10:56 +08:00 · 3 h 12 min after your counterpart's
/// previous message]`. `None` for a message stored without a time.
pub fn sent_stamp(sent_ms : Int64, previous~ : Int64?) -> String? {
  guard sent_ms > 0L else { return None }
  guard local_time(sent_ms) is Some(at) else { return None }
  match previous {
    Some(previous) if previous <= sent_ms =>
      Some(
        "[sent \{at} · \{elapsed_words(sent_ms - previous)} after your counterpart's previous message]",
      )
    _ => Some("[sent \{at}]")
  }
}

///|
/// `user_model_parts` with the person's message stamped by `sent_stamp`. A
/// scheduled turn's input is the session's own time and carries no stamp:
/// it states the time in its own words (`local_time`).
pub fn user_model_parts_at(
  message : UserMessage,
  sent_ms : Int64,
  previous~ : Int64?,
) -> Array[@deepseek.ContentPart]? {
  guard user_model_parts(message) is Some(parts) else { return None }
  guard is_person_message(message) &&
    sent_stamp(sent_ms, previous~) is Some(stamp) else {
    return Some(parts)
  }
  Some(
    match parts {
      [Text(text)] => [Text("\{stamp}\n\{text}")]
      parts => [Text("\{stamp}\n"), ..parts]
    },
  )
}

///|
/// The line a model sees in place of a message delivered as a message
/// notification: `[message m3: 4 sentences, 1 link]`.
pub fn notification_model_text(id~ : String, summary~ : String) -> String {
  "[message \{id}: \{summary}]"
}

///|
/// The line a model sees above a message that interrupted its turn.
pub const InterruptNotice : String = "[your counterpart interrupted your turn to say this now]"

///|
/// The model-facing parts of a user message: its content, a message
/// notification in place of the content, or nothing for a notification that
/// arrived while muted.
pub fn user_model_parts(message : UserMessage) -> Array[@deepseek.ContentPart]? {
  match message.delivery() {
    None => Some(to_deepseek_parts(message.content()))
    Some(Notification(muted=true, ..)) => None
    Some(Notification(id~, summary~, muted=false)) =>
      Some([Text(notification_model_text(id~, summary~))])
    Some(Interrupt) =>
      Some(
        match to_deepseek_parts(message.content()) {
          [Text(text)] => [Text("\{InterruptNotice}\n\{text}")]
          parts => [Text("\{InterruptNotice}\n"), ..parts]
        },
      )
  }
}
