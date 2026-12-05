///|
async test "a step that only calls a hidden tool emits no reasoning message" {
  @async.with_task_group() <| group => {
    let hits : Ref[Int32] = { val: 0, }
    guard serve_chat_completions(
        group,
        "local TCP bind unavailable; skipping hidden tool test",
        max_connections=2,
        (_request, _body, conn) => {
          hits.val += 1
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": "text/event-stream",
          })
          if hits.val == 1 {
            conn.text.write(
              "data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"hidden-step-proof\"}}]}\n\n",
            )
            // Blank prose beside the hidden call still counts as none.
            conn.text.write(
              "data: {\"choices\":[{\"delta\":{\"content\":\"\\n\"}}]}\n\n",
            )
            conn.text.write(
              "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"call_1\",\"function\":{\"name\":\"peek\",\"arguments\":\"{}\"}}]}}]}\n\n",
            )
          } else {
            conn.text.write(
              "data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"visible-step-proof\"}}]}\n\n",
            )
            conn.text.write(
              "data: {\"choices\":[{\"delta\":{\"content\":\"done\"}}]}\n\n",
            )
          }
          conn.text.write("data: [DONE]\n\n")
        },
      )
      is Some(url) else {
      return
    }
    @emit.open()
    defer @emit.close()
    ignore(drain_emitted())
    let peek = @agent_tool.AgentToolDefinition(
      name="peek",
      description="Hidden tool.",
      schema=JsonSchema({ "type": "object" }),
      execute=Sync(_args => @agent_tool.respond("seen")),
      hidden_from_counterpart=true,
    )
    let result = @agent.run_turn_in_scope(
      runtime=AgentRuntime(),
      scope=AgentTaskScope(group),
      api_key="test-key",
      model=Deepseek(V4Flash),
      session=Session(SessionId("hidden-tool"), system_prompt="system"),
      content=Content([Text("go")]),
      append_item=(session, item) => session.append(item),
      max_steps=3,
      api_url=url,
      tools=Tools([peek]),
    )
    // The log keeps both reasonings; only the visible step's is emitted.
    let stored = [
      for event in result.events() if event.item() is Assistant(message) => {
        message.reasoning_content()
      }
    ]
    assert_eq(stored, [Some("hidden-step-proof"), Some("visible-step-proof")])
    let reasonings = [
      for entry in drain_emitted() if entry
      is { "event": String("reasoning_message"), "content": String(text), .. } &&
      text.contains("-step-proof") => text
    ]
    assert_eq(reasonings, ["visible-step-proof"])
  }
}
