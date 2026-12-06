///|
/// Route one editor/diff annotation to whichever composer owns the document:
/// Codex or the active Host Earthshine chat.
fn route_editor_annotation(
  model : Model,
  file~ : @pathx.Relative,
  range~ : @common.Range,
  quote~ : String,
  comment~ : String,
  side~ : @mention_context.AnnotationSide = WorkingRevision,
  clear~ : @cmd.Cmd,
  miss_cmd~ : @cmd.Cmd,
) -> (@cmd.Cmd, Model) {
  let mention = @composer.Mention::editor_annotation(
    file.0,
    range,
    quote,
    comment,
    side~,
  )
  if model.screen is Codex {
    return (
      clear,
      {
        ..model,
        codex: model.codex.with_editor_comment(
          file.0,
          range,
          comment,
          quote,
          side~,
        ),
      },
    )
  }
  guard model.active_conversation() is Some(conv) else {
    return (miss_cmd, model)
  }
  (
    clear,
    model.replace_conversation(
      conv.with_draft_mentions(draft => draft.with_mention(mention)),
    ),
  )
}

///|
fn apply_all_editor_feedback(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> (@cmd.Cmd, Model) {
  match model.screen {
    Chat => send_active_conversation(dispatch, model)
    Codex => {
      let input = model.codex_composer_input()
      update_codex_composer_action(
        dispatch,
        @composer.DraftSubmitted(identity=input.identity, draft=input.draft),
        model,
      )
    }
  }
}

///|
/// Single-pass interceptor for editor/diff feedback messages from `@fileeditor`.
fn try_update_editor_feedback(
  dispatch : @cmd.Emit[Msg],
  msg : @fileeditor.Msg,
  model : Model,
) -> (@cmd.Cmd, Model)? {
  match msg {
    EditorCommentAdded(resource~, file~, range~, quote~, comment~, feedback_id~) =>
      Some(
        route_editor_annotation(
          model,
          file~,
          range~,
          quote~,
          comment~,
          clear=@fileeditor.remove_editor_feedback(resource, feedback_id),
          miss_cmd=@cmd.none,
        ),
      )
    // Prefer the modified line for additions/context; retain the original line
    // for original-only deletions so deleted-line chips never claim stale columns.
    DiffCommentAdded(
      file~,
      original_line_number~,
      modified_line_number~,
      quote~,
      comment~,
      resource~,
      feedback_id~,
    ) => {
      let clear = match (resource, feedback_id) {
        (Some(resource), Some(feedback_id)) =>
          @fileeditor.remove_editor_feedback(resource, feedback_id)
        _ => @cmd.none
      }
      let end_column = if quote.is_empty() { 1 } else { quote.length() + 1 }
      let (line_number, side) = match modified_line_number {
        Some(line_number) if line_number >= 1 =>
          (line_number, @mention_context.WorkingRevision)
        _ =>
          match original_line_number {
            Some(line_number) if line_number >= 1 =>
              (line_number, @mention_context.OriginalRevision)
            _ => return Some((clear, model))
          }
      }
      Some(
        route_editor_annotation(
          model,
          file~,
          range=@common.Range(line_number, 1, line_number, end_column),
          quote~,
          comment~,
          side~,
          clear~,
          miss_cmd=clear,
        ),
      )
    }
    ApplyEditorFeedback(_) | ApplyAllFeedback =>
      Some(apply_all_editor_feedback(dispatch, model))
    _ => None
  }
}
