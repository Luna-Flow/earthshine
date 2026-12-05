///|
/// The person answers one of the session's requests from its card in the
/// transcript on screen. The answer travels as `answer_request` through the
/// same session-command path a goal does, so it reaches the engine whether or
/// not a turn is running. The card turns into the answer only when the
/// engine's durable notice arrives, the same way it does on every other
/// client; a refused answer (already answered elsewhere) is reported like any
/// refused session command.
fn Model::answer_request(
  self : Model,
  dispatch : @cmd.Emit[Msg],
  slot : String,
  id : String,
  answer : @wire.RequestAnswer,
) -> (@cmd.Cmd, Model) {
  guard self.transcript_slot().map(value => value.key()) == Some(slot) &&
    self.screen is Chat &&
    self.active_conversation() is Some(conv) &&
    !conv.is_archived_read_only() else {
    return (@cmd.none, self)
  }
  apply_engine_action(
    dispatch,
    self,
    conv,
    Send(@wire.AnswerRequest(id~, answer~, text=None)),
  )
}
