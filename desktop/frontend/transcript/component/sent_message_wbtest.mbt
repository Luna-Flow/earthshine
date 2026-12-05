///|
fn sent_row(
  sequence : Int32,
  text : String,
  finished~ : Bool = false,
) -> VisibleRow {
  {
    identity: "row\{sequence}",
    item: {
      kind: Assistant(
        reasoning=None,
        prose=None,
        calls=[
          {
            call_id: "send-\{sequence}",
            children: [],
            name: "send",
            arguments: Some(({ "text": text } : Json).stringify()),
            outcome: Done(
              content=Content([
                Text(
                  "Sent to the person you work with; you are not told whether they read it. What they see follows.\n\{text}",
                ),
              ]),
              is_error=false,
              brief=Some("sent"),
            ),
          },
        ],
        replay=false,
        finished~,
        end_sequence=None,
      ),
      ts: None,
      sequence: Some(sequence),
    },
    turn: None,
    streaming: false,
  }
}

///|
fn sent_test_row(kind : @transcript.ItemKind, sequence : Int32) -> VisibleRow {
  {
    identity: "row\{sequence}",
    item: { kind, ts: None, sequence: Some(sequence), },
    turn: None,
    streaming: false,
  }
}

///|
fn sent_prose(text : String, sequence : Int32) -> VisibleRow {
  sent_test_row(
    Assistant(
      reasoning=None,
      prose=Some(text),
      calls=[],
      replay=false,
      finished=true,
      end_sequence=None,
    ),
    sequence,
  )
}

///|
/// An ordinary turn that sent a message before its answer, then a scheduled
/// turn that sent one among words that are no reply.
fn sent_test_rows() -> Array[VisibleRow] {
  [
    sent_test_row(User(content=Content([Text("Good morning")])), 1),
    sent_row(2, "Starting on the build now."),
    sent_prose("The build is fixed.", 3),
    sent_test_row(
      Notice(
        label=@transcript.ScheduledTurnNoticeLabel,
        brief=Some("Scheduled turn"),
        is_error=false,
        body=Some("This is a scheduled turn"),
      ),
      4,
    ),
    sent_row(5, "I noticed the nightly job failed."),
    sent_prose("A quiet thought.", 6),
  ]
}

///|
/// What minimal mode shows: sent messages, prose and notes, in order.
fn minimal_shown(input : Input) -> Array[String] {
  let shown = []
  for block in input.minimal_blocks().to_array() {
    guard block.content is Minimal(Messages(parts)) else { continue }
    for part in parts {
      match part.content {
        Sent(text~, ..) => shown.push("sent: \{text}")
        Prose(text~, ..) => shown.push("prose: \{text}")
        Note(text~, ..) => shown.push("note: \{text}")
        Activity(entries, ..) =>
          for entry in entries {
            if entry is Call(call) {
              shown.push("call: \{call.tool_name}")
            }
          }
        _ => ()
      }
    }
  }
  shown
}

///|
test "minimal mode shows a sent message as a message, also inside a scheduled turn" {
  let input = minimal_test_input(sent_test_rows())
  assert_eq(minimal_shown(input), [
    "sent: Starting on the build now.",
    "prose: The build is fixed.",
    "note: \{ui(English, ScheduledTurnTaken)}",
    "sent: I noticed the nightly job failed.",
  ])
}

///|
test "detailed mode shows a sent message as a message row, not as a call" {
  let input = minimal_test_input(sent_test_rows())
  let keys = []
  for block in stream_blocks({ ..input, minimal: false, }).to_array() {
    guard block.content is Item(item~, ..) &&
      item.kind is Assistant(calls~, ..) &&
      !calls.is_empty() else {
      continue
    }
    let rows = tool_run_views(
      on_open=_ => @cmd.none,
      assistant_name="Earthshine",
      calls,
    )
    for key, _ in rows {
      keys.push(key)
    }
  }
  assert_eq(keys, ["sent\u{0}send-2\u{0}0", "sent\u{0}send-5\u{0}0"])
}

///|
test "a sent message reads as what the person saw, and a refused send as a call" {
  guard sent_row(1, "Hello.").item.kind is Assistant(calls=[call], ..) else {
    fail("expected one call")
  }
  assert_eq(call.sent_message(), Some("Hello."))
  // Before its result, the call reads as the text it asked to send.
  let pending = { ..call, outcome: Pending(output=None), }
  assert_eq(pending.sent_message(), Some("Hello."))
  // A long text's message is its summary with the file's path, as the
  // result says.
  let long = {
    ..call,
    outcome: Done(
      content=Content([
        Text(
          "Sent.\nThe summary.\n\nThe whole message is in `/s/messages/sent-1.md`.",
        ),
      ]),
      is_error=false,
      brief=Some("sent"),
    ),
  }
  assert_eq(
    long.sent_message(),
    Some("The summary.\n\nThe whole message is in `/s/messages/sent-1.md`."),
  )
  let refused = {
    ..call,
    outcome: Done(
      content=Content([Text("send needs some text.\nCall send.")]),
      is_error=true,
      brief=None,
    ),
  }
  assert_eq(refused.sent_message(), None)
  let input = minimal_test_input([
    sent_test_row(
      Assistant(
        reasoning=None,
        prose=None,
        calls=[refused],
        replay=false,
        finished=false,
        end_sequence=None,
      ),
      1,
    ),
  ])
  assert_eq(minimal_shown(input), ["call: send"])
}
