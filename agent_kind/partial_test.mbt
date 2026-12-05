///|
fn save(arguments : Json) -> @agent_tool.ToolOutput raise {
  guard @agent_kind.partial_report_tool().execute is Sync(execute) &&
    execute(arguments) is Respond(output) else {
    fail("expected a synchronous response")
  }
  output
}

///|
test "save_partial_report keeps working and says what it kept" {
  let tool = @agent_kind.partial_report_tool()
  assert_eq(tool.name, @protocol.PartialReportTool)
  // It neither ends the run nor captures a report.
  assert_false(tool.is_control())
  let saved = save({ "text": "a.mbt:3 calls f" })
  assert_false(saved.is_error)
  assert_true(
    saved.content.contains("saved (15 characters)"),
    msg=saved.content,
  )
  let long = save({ "text": String::make(@protocol.PartialTextChars + 1, 'x') })
  assert_false(long.is_error)
  assert_true(long.content.contains("only its first"), msg=long.content)
  assert_true(save({ "text": "  " }).is_error)
  assert_true(save({}).is_error)
}
