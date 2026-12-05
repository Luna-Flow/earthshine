///|
test "a stored session reads back its requests and their answers" {
  let events =
    #|{"sequence":1,"item":{"kind":"assistant","payload":{"content":"","tool_calls":[{"id":"a","name":"ask","arguments":"{\"question\":\"Which branch?\",\"options\":[\"main\",\"dev\"]}"},{"id":"r","name":"rescope","arguments":"{\"proposal\":\"the parser only\"}"}]}}},
    #|{"sequence":2,"item":{"kind":"tool_result","payload":{"tool_call_id":"a","tool_name":"ask","content":"Request r1 is with your counterpart.","is_error":false,"brief":"request r1"}}},
    #|{"sequence":3,"item":{"kind":"tool_result","payload":{"tool_call_id":"r","tool_name":"rescope","content":"Request r2 is with your counterpart.","is_error":false,"brief":"request r2"}}},
    #|{"sequence":4,"item":{"kind":"runtime_notice","payload":{"content":"[request r2 declined]\nYour counterpart declined your proposed scope."}}}
  let items = transcript_from_session(session_reply(events))
  guard items[0].kind is @transcript.Assistant(calls=[ask, rescope], ..) else {
    fail("expected the two calls")
  }
  assert_eq(
    ask.request_card(),
    Some({
      id: "r1",
      kind: Ask,
      text: "Which branch?",
      options: ["main", "dev"],
    }),
  )
  assert_eq(
    rescope.request_card(),
    Some({ id: "r2", kind: Rescope, text: "the parser only", options: [], }),
  )
  let answered = @transcript.answered_requests(items)
  assert_eq(answered.get("r1"), None)
  assert_eq(answered.get("r2"), Some(@protocol.RequestAnswer::Decline))
}
