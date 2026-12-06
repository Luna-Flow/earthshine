///|
fn window_session() -> @agent_session.Session {
  @agent_session.Session(SessionId("window"), system_prompt="system")
  .append(User(UserMessage(Content([Text("question one")]))))
  .append(Terminal(Finished("answer one")))
  .append(User(UserMessage(Content([Text("question two")]))))
  .append(Terminal(Finished("answer two")))
  .append(User(UserMessage(Content([Text("question three")]))))
  .append(Terminal(Finished("answer three")))
}

///|
fn request_texts(request : Json) -> Array[String] raise {
  request_messages(request).map(message => message_content(message))
}

///|
async test "past the high mark the session gets one step to keep, then the turns leave" {
  @async.with_task_group() <| group => {
    let requests : Array[Json] = []
    let handle = request => {
      if is_checkpoint_request(request) {
        fail("a windowed session is never summarised")
      }
      requests.push(request)
      match requests.length() {
        1 => Sse(sse_tool_call("call_1", "probe", 600_000))
        2 => Sse(sse_tool_call("call_2", "probe", 600_000))
        _ => Sse(sse_final("done", 200_000))
      }
    }
    guard auto_compact_test_server(group, handle) is Some(url) else { return }
    let compacted : Array[(Int32, Int32)] = []
    let moved : Array[(Int32, Int32)] = []
    let window : @agent.ContextWindow = {
      high_percent: 50,
      low_percent: 30,
      compact: (from, to) => {
        compacted.push((from, to))
        "- a note I wrote"
      },
      moved: (from, to) => moved.push((from, to)),
    }
    let result = @agent.run_turn_in_scope(
      runtime=AgentRuntime(),
      scope=AgentTaskScope(group),
      api_key="test-key",
      model=Deepseek(V4Flash),
      session=window_session(),
      content=Content([Text("keep grinding")]),
      append_item=(session, item) => session.append(item),
      api_url=url,
      tools=probe_tools(["result-1", "result-2"]),
      context_window=window,
    )
    assert_eq(finished_answer(result), "done")
    assert_eq(requests.length(), 3)
    guard compacted is [(1, to)] else { fail("expected one compact") }
    assert_eq(moved, [(1, to)])
    // The second request is the last look: it ends with the compact notice.
    let second = request_texts(requests[1])
    let notice = second[second.length() - 1]
    assert_true(notice.has_prefix("[compact] events 1..\{to}\n"))
    assert_true(
      notice.contains("Already kept from these turns:\n- a note I wrote"),
    )
    // The third request no longer holds what left, and nothing stands in
    // for it; the turn in progress stays.
    let third = request_texts(requests[2]).join("\n")
    let turns = [
      (2, "question one"),
      (4, "question two"),
      (6, "question three"),
    ]
    for turn in turns {
      let (terminal, text) = turn
      assert_eq(third.contains(text), terminal > to)
    }
    // The notice belongs to the turn in progress, so it stays with it.
    assert_true(third.contains("keep grinding"))
    assert_true(third.contains("[compact] events 1..\{to}"))
    assert_true(
      result
      .events()
      .iter()
      .any(event => {
        event.item() is WindowMove(record) &&
        record.from_sequence() == 1 &&
        record.to_sequence() == to
      }),
    )
    assert_false(
      result.events().iter().any(event => event.item() is Summary(_)),
    )
  }
}

///|
async test "a compact notice left at the end of a turn moves the window when the next turn starts" {
  @async.with_task_group() <| group => {
    let requests : Array[Json] = []
    let handle : (Json) -> MockReply raise = request => {
      requests.push(request)
      match requests.length() {
        1 => Sse(sse_tool_call("call_1", "probe", 600_000))
        _ => Sse(sse_final("done", 200_000))
      }
    }
    guard auto_compact_test_server(group, handle) is Some(url) else { return }
    let moved : Array[(Int32, Int32)] = []
    let window : @agent.ContextWindow = {
      high_percent: 50,
      low_percent: 30,
      compact: (_, _) => "",
      moved: (from, to) => moved.push((from, to)),
    }
    let first = @agent.run_turn_in_scope(
      runtime=AgentRuntime(),
      scope=AgentTaskScope(group),
      api_key="test-key",
      model=Deepseek(V4Flash),
      session=window_session(),
      content=Content([Text("first task")]),
      append_item=(session, item) => session.append(item),
      api_url=url,
      tools=probe_tools(["result-1"]),
      context_window=window,
    )
    // The model answered the notice by finishing: no move yet.
    assert_eq(finished_answer(first), "done")
    assert_eq(moved, [])
    let second = @agent.run_turn_in_scope(
      runtime=AgentRuntime(),
      scope=AgentTaskScope(group),
      api_key="test-key",
      model=Deepseek(V4Flash),
      session=first,
      content=Content([Text("second task")]),
      append_item=(session, item) => session.append(item),
      api_url=url,
      tools=probe_tools([]),
      context_window=window,
    )
    assert_eq(finished_answer(second), "done")
    guard moved is [(1, _)] else { fail("expected the move at turn start") }
    let texts = request_texts(requests[requests.length() - 1]).join("\n")
    assert_false(texts.contains("question one"))
    assert_true(texts.contains("second task"))
  }
}

///|
async test "below the high mark nothing leaves" {
  @async.with_task_group() <| group => {
    let handle : (Json) -> MockReply raise = _ => {
      Sse(sse_final("done", 400_000))
    }
    guard auto_compact_test_server(group, handle) is Some(url) else { return }
    let window : @agent.ContextWindow = {
      high_percent: 50,
      low_percent: 30,
      compact: (_, _) => fail("no compact below the high mark"),
      moved: (_, _) => fail("no move below the high mark"),
    }
    let result = @agent.run_turn_in_scope(
      runtime=AgentRuntime(),
      scope=AgentTaskScope(group),
      api_key="test-key",
      model=Deepseek(V4Flash),
      session=window_session(),
      content=Content([Text("small task")]),
      append_item=(session, item) => session.append(item),
      api_url=url,
      tools=probe_tools([]),
      context_window=window,
    )
    assert_eq(finished_answer(result), "done")
    assert_eq(result.window_start(), 1)
  }
}

///|
async test "a windowed session reaching the ceiling yields without a summary" {
  @async.with_task_group() <| group => {
    let handle = request => {
      if is_checkpoint_request(request) {
        fail("a windowed session is never summarised")
      }
      Sse(sse_tool_call("call_1", "probe", 900_000))
    }
    guard auto_compact_test_server(group, handle) is Some(url) else { return }
    let window : @agent.ContextWindow = {
      high_percent: 50,
      low_percent: 30,
      compact: (_, _) => "",
      moved: (_, _) => (),
    }
    let result = @agent.run_turn_in_scope(
      runtime=AgentRuntime(),
      scope=AgentTaskScope(group),
      api_key="test-key",
      model=Deepseek(V4Flash),
      session=window_session(),
      content=Content([Text("huge task")]),
      append_item=(session, item) => session.append(item),
      api_url=url,
      tools=probe_tools(["result-1"]),
      context_window=window,
    )
    assert_true(yield_notice(result).contains("oldest turns leave the context"))
    assert_false(
      result.events().iter().any(event => event.item() is Summary(_)),
    )
  }
}
