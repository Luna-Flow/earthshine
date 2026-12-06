///|
/// A session whose context is a window onto its journal (see "The context
/// window" in docs/plans/earthshine-architecture.md). When the model's
/// reported usage passes `high_percent` of its context window, the oldest
/// whole turns that bring it under `low_percent` are about to leave: the
/// session is told at a step boundary (compact), and at the next step
/// boundary a `WindowMove` takes them out of the projection. Nothing is
/// summarised.
///
/// `compact(from, to)` gives the lines shown under the compact notice — what
/// the session already kept of those events — and prepares whatever records
/// notes written in reply as coming from them. `moved(from, to)` is called
/// once they left.
pub(all) struct ContextWindow {
  high_percent : Int32
  low_percent : Int32
  compact : async (Int32, Int32) -> String
  moved : async (Int32, Int32) -> Unit
}

///|
/// First line of the compact notice, followed by the event range:
/// `[compact] events <from>..<to>`.
pub const CompactNoticePrefix : String = "[compact] events "

///|
fn compact_notice(from : Int32, to : Int32, kept : String) -> String {
  let lines = [
    "\{CompactNoticePrefix}\{from}..\{to}",
    "The turns from event \{from} to event \{to} leave your context at the next step. They stay in your journal; what comes back of them comes back through your memory.",
    "Anything in them you want to keep and have not kept yet can still be written down with write_memory; notes written now remember these turns, so read_memory can bring their text back. Writing nothing is fine.",
  ]
  if !kept.is_blank() {
    lines.push("Already kept from these turns:")
    lines.push(kept)
  }
  lines.join("\n")
}

///|
/// The range of a compact notice still waiting for its window move: the
/// latest compact notice in the window, unless a later move already took its
/// turns out.
fn pending_compact(session : @agent_session.Session) -> (Int32, Int32)? {
  let start = session.window_start()
  let events = session.events()
  for i in (events.length() - 1)>=..0 {
    let event = events[i]
    if event.sequence() < start {
      return None
    }
    match event.item() {
      WindowMove(_) => return None
      Runtime(notice) =>
        if notice.content().strip_prefix(CompactNoticePrefix) is Some(rest) {
          return compact_range(rest)
        }
      _ => ()
    }
  }
  None
}

///|
/// `<from>..<to>` at the start of `text`, up to its first line break.
fn compact_range(text : StringView) -> (Int32, Int32)? {
  let numbers : Array[Int32] = [0]
  for c in text {
    match c {
      '0'..<='9' => {
        let last = numbers.length() - 1
        numbers[last] = numbers[last] * 10 + (c.to_int() - '0'.to_int())
      }
      '.' => if numbers.length() == 1 { numbers.push(0) }
      '\n' => break
      _ => return None
    }
  }
  guard numbers is [from, to] && from > 0 && to >= from else { return None }
  Some((from, to))
}

///|
/// The oldest whole turns in the window whose departure brings an estimated
/// `used` tokens under `target`, as `(from, to)`: `to` is the terminal of the
/// last turn leaving. Each turn's share of `used` is its share of the
/// window's stored size. The turn in progress never leaves; `None` when no
/// finished turn is in the window.
fn leaving_turns(
  session : @agent_session.Session,
  used~ : Int64,
  target~ : Int64,
) -> (Int32, Int32)? {
  let start = session.window_start()
  let turns : Array[(Int32, Int64)] = [] // terminal sequence, stored size
  let mut size = 0L
  let mut total = session.system_prompt().length().to_int64()
  for event in session.events() {
    if event.sequence() < start {
      continue
    }
    let bytes = ToJson::to_json(event).stringify().length().to_int64()
    size += bytes
    total += bytes
    if event.item() is Terminal(_) {
      turns.push((event.sequence(), size))
      size = 0
    }
  }
  guard !turns.is_empty() && total > 0 else { return None }
  let mut remaining = used
  let mut through = None
  for turn in turns {
    if remaining <= target {
      break
    }
    let (terminal, bytes) = turn
    remaining -= used * bytes / total
    through = Some(terminal)
  }
  through.map(to => (start, to))
}

///|
/// The window's work at a step boundary: first the move a compact notice
/// announced, then, when the last response passed the high mark, the next
/// compact notice.
async fn AgentLoop::step_window(
  self : Self,
  session : @agent_session.Session,
) -> @agent_session.Session {
  guard self.context_window is Some(window) else { return session }
  if pending_compact(session) is Some((from, to)) {
    let item = session.window_move_item(through=to) catch {
      // The notice no longer names a whole turn in the window; nothing moves.
      _ => return session
    }
    let session = self.append(session, item)
    (window.moved)(from, to)
    self.messages.clear()
    self.messages.append(session.chat_messages())
    // The last usage measured the context before the move.
    self.last_usage = None
    return session
  }
  guard self.last_usage is Some(usage) &&
    self.at_context_share(usage.total_tokens.to_int64(), window.high_percent) else {
    return session
  }
  let target = self.client.context_window().to_int64() *
    window.low_percent.to_int64() /
    100
  guard leaving_turns(session, used=usage.total_tokens.to_int64(), target~)
    is Some((from, to)) else {
    return session
  }
  let kept = (window.compact)(from, to)
  self.append_runtime_notice(session, compact_notice(from, to, kept))
}
