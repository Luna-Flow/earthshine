///|
/// The source of the optional instructions added to the working prompt.
#derive(Eq)
pub(all) enum Prompt {
  BuiltinMoonBitGuide
  Custom(String)
}

///|
/// Assemble the complete base system prompt for the selected model.
/// Supported models currently share the same working and tool instructions.
/// Empty custom text retains those instructions without optional content.
pub fn system_prompt_for_model(
  _model : @deepseek.Model,
  prompt~ : Prompt = BuiltinMoonBitGuide,
) -> String {
  let additional = match prompt {
    BuiltinMoonBitGuide => moonbit_syntax_and_api()
    Custom(text) => text
  }
  if additional.is_empty() {
    default_prompt()
  } else {
    default_prompt() + "\n\n" + additional
  }
}

///|
/// The charter: the part of the default prompt between `<charter>` and
/// `</charter>`, without the tags, trimmed. A session whose stored prompt
/// predates the current charter is sent this text once (see `luna_tool`'s
/// `Luna::begin_turn`).
pub fn charter() -> String {
  let text = default_prompt()
  guard text.find("<charter>") is Some(start) &&
    text.find("</charter>") is Some(end) &&
    end > start else {
    return ""
  }
  text[start + "<charter>".length():end].trim().to_owned()
}

///|
test "the charter is the tagged section of the default prompt" {
  let charter = charter()
  assert_true(charter.has_prefix("You are one session of Earthshine."))
  assert_false(charter.contains("<charter>"))
  assert_true(default_prompt().contains(charter))
}

///|
/// Prompt *wording* is authored in the two Markdown sources and its quality is
/// exercised end-to-end by the `eval/prompt_task` suite. Asserting on
/// individual phrases of the generated prompt here only mirrors those documents
/// and breaks on every rewording, so this package pins just the selection
/// contract.
test "model-selected prompts include working instructions and language guide" {
  let expected = default_prompt() + "\n\n" + moonbit_syntax_and_api()
  assert_eq(system_prompt_for_model(Deepseek(V4Flash)), expected)
  assert_eq(system_prompt_for_model(Deepseek(V4Pro)), expected)
}

///|
test "custom prompts preserve working instructions and literal text" {
  for text in ["", "  Project instructions\n中文与 `code`\n"] {
    let expected = if text.is_empty() {
      default_prompt()
    } else {
      default_prompt() + "\n\n" + text
    }
    assert_eq(
      system_prompt_for_model(Deepseek(V4Pro), prompt=Custom(text)),
      expected,
    )
  }
}
