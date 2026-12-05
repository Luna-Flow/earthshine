///|
fn decline_row(sequence : Int32) -> @transcript.TranscriptItem {
  {
    kind: Assistant(
      reasoning=None,
      prose=None,
      calls=[
        {
          call_id: "d",
          children: [],
          name: "decline",
          arguments: Some(
            "{\"constraint\":\"no write access\",\"alternatives\":[\"a patch\"]}",
          ),
          outcome: Done(
            content=Content([Text("Request r1 is with your counterpart.")]),
            is_error=false,
            brief=Some("request r1"),
          ),
        },
      ],
      replay=false,
      finished=false,
      end_sequence=None,
    ),
    ts: None,
    sequence: Some(sequence),
  }
}

///|
fn answer_row(sequence : Int32) -> @transcript.TranscriptItem {
  {
    kind: Notice(
      label=@transcript.RequestNoticeLabel,
      brief=None,
      is_error=false,
      body=Some("[request r1 accepted]\nYour counterpart accepted."),
    ),
    ts: None,
    sequence: Some(sequence),
  }
}

///|
fn minimal_requests(input : Input) -> Array[RequestView] {
  let found = []
  for block in input.minimal_blocks().to_array() {
    guard block.content is Minimal(Messages(parts)) else { continue }
    for part in parts {
      if part.content is Request(view) {
        found.push(view)
      }
    }
  }
  found
}

///|
fn detailed_requests(input : Input) -> Array[RequestView] {
  let found = []
  for block in stream_blocks({ ..input, minimal: false, }).to_array() {
    if block.content is Item(requests~, ..) {
      found.append(requests)
    }
  }
  found
}

///|
test "a pending request is a card the person can answer, in both modes" {
  let input = minimal_test_input(VisibleRow::history([decline_row(1)]))
  let expected : RequestView = {
    card: {
      id: "r1",
      kind: Decline,
      text: "no write access",
      options: ["a patch"],
    },
    answer: None,
    answerable: true,
  }
  assert_true(minimal_requests(input) == [expected])
  assert_true(detailed_requests(input) == [expected])
  // A read-only transcript shows the card without the buttons.
  let archived = { ..input, archived: true, }
  assert_true(
    minimal_requests(archived) == [{ ..expected, answerable: false, }],
  )
}

///|
test "the durable answer notice turns the card into its answer" {
  // However the answer was given (this client, another one, the TUI), the
  // engine's notice is what the card reads.
  let input = minimal_test_input(
    VisibleRow::history([decline_row(1), answer_row(2)]),
  )
  assert_true(
    minimal_requests(input)
    is [{ answer: Some(Accept), card: { id: "r1", .. }, .. }],
  )
  assert_true(
    detailed_requests(input)
    is [{ answer: Some(Accept), card: { id: "r1", .. }, .. }],
  )
}

///|
test "a refused decline stays an ordinary call" {
  let refused : @transcript.TranscriptItem = {
    kind: Assistant(
      reasoning=None,
      prose=None,
      calls=[
        {
          call_id: "d",
          children: [],
          name: "decline",
          arguments: Some("{}"),
          outcome: Done(
            content=Content([Text("decline needs the constraint")]),
            is_error=true,
            brief=None,
          ),
        },
      ],
      replay=false,
      finished=false,
      end_sequence=None,
    ),
    ts: None,
    sequence: Some(1),
  }
  let input = minimal_test_input(VisibleRow::history([refused]))
  assert_true(minimal_requests(input).is_empty())
}
