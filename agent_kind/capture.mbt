///|
/// The `parse` a capture tool wants, assembled from a report's own decoder
/// and contract validator: a decode failure becomes a single problem, and a
/// decoded-but-invalid report becomes the validator's problem list. Both
/// reject, so the model retries instead of finishing with an unusable report.
pub fn[T] validated(
  parsed : Result[T, String],
  validate : (T) -> Array[String],
) -> Result[T, Array[String]] {
  match parsed {
    Err(message) => Err([message])
    Ok(report) => {
      let problems = validate(report)
      if problems.is_empty() {
        Ok(report)
      } else {
        Err(problems)
      }
    }
  }
}

///|
/// Build a submit-style capture tool: the child calls it exactly once with
/// its structured result; `parse` validates, a valid value is captured into
/// the runner-owned ref, and the run ends via `Control(Finish)`. Invalid
/// output is rejected with an error result so the model retries instead of
/// finishing with nothing.
///
/// Declared a control tool: its action is loop flow with a few bytes of
/// result, so the context-ceiling salvage honors a pending capture instead
/// of skip-closing it — without this, a child hitting the ceiling on its
/// submitting step would lose its finished result.
pub fn[T] capture_tool(
  name~ : String,
  description~ : String,
  schema~ : @agent_tool.JsonSchema,
  parse~ : (Json) -> Result[T, Array[String]],
  captured : Ref[T?],
  finished_note~ : (T) -> String = _value => "submitted",
) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name~,
    description~,
    schema~,
    execute=Sync(args => {
      match parse(args) {
        Err(problems) =>
          @agent_tool.respond(
            "\{name} rejected: \{problems.join("; ")}",
            is_error=true,
            brief=name,
          )
        Ok(value) => {
          captured.val = Some(value)
          @agent_tool.ToolAction::finish(finished_note(value))
        }
      }
    }),
    control=true,
  )
}

///|
/// The `save_partial_report` tool: the run keeps the text of its last call,
/// and a launcher that sees the run end without a report hands that text over
/// instead (`@agent_subagent.partial_of` reads it back from the transcript).
/// It ends nothing and captures nothing, so a run can call it early and call
/// it again as it learns more.
pub fn partial_report_tool() -> @agent_tool.AgentToolDefinition {
  let limit = @protocol.PartialTextChars
  AgentToolDefinition(
    name=@protocol.PartialReportTool,
    description=(
      $|Save a short partial report: what you have found so far, with file:line
      $|citations, and what is still open. Each call replaces the previous one. It
      $|does not end the run and is not your report; it is what the agent that
      $|started you receives if you end without submitting one (steps or context
      $|run out, or you are stopped). At most \{limit} characters are kept.
    ),
    schema=JsonSchema({
      "type": "object",
      "properties": { "text": { "type": "string" } },
      "required": ["text"],
    }),
    execute=Sync(args => {
      guard args is { "text": String(text), .. } && !text.is_blank() else {
        return @agent_tool.respond(
          "\{@protocol.PartialReportTool} rejected: text must be a non-empty string",
          is_error=true,
        )
      }
      let length = text.char_length()
      let kept = if length > limit {
        "saved; only its first \{limit} of \{length} characters are kept"
      } else {
        "saved (\{length} characters)"
      }
      @agent_tool.respond(
        "\{kept}. Keep working; call it again when you learn more.",
        brief=@protocol.PartialReportTool,
      )
    }),
    concurrent_safe=true,
  )
}
