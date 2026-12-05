///|
test "answering a request from its card sends answer_request for the conversation on screen" {
  let dispatch = test_dispatch()
  let model = test_model()
  guard model.transcript_slot() is Some(slot) else {
    fail("expected a transcript on screen")
  }
  let before = model.submission_sequence
  // A card from a transcript no longer on screen sends nothing.
  let (_, stale) = update(
    dispatch,
    RequestAnswerChosen(slot="elsewhere", id="r1", answer=Accept),
    model,
  )
  assert_eq(stale.submission_sequence, before)
  let (_, sent) = update(
    dispatch,
    RequestAnswerChosen(slot=slot.key(), id="r1", answer=Accept),
    model,
  )
  // The command went out under a fresh submission id, through the same
  // session-command path a goal takes.
  assert_eq(sent.submission_sequence, before + 1)
  assert_eq(@wire.AnswerRequest(id="r1", answer=Accept, text=None).to_json(), {
    "command": "answer_request",
    "id": "r1",
    "answer": "accept",
  })
}
