///|
/// Resolve the owning composer without changing navigation or borrowing a
/// different host's credentials.
fn Model::command_result_input(
  self : Model,
  owner : @interop.ConversationIdentity,
) -> @composer.Input? {
  match owner {
    @interop.Host(key) => {
      guard self.find_conversation(key.channel, key.session) is Some(conv) else {
        return None
      }
      let target = {
        ..self.activate(key.channel, key.session, conv.project()),
        screen: Chat,
      }
      let input = target.composer_input()
      Some(
        if self.focused == key.channel {
          input
        } else {
          {
            ..input,
            presentation: {
              ..input.presentation,
              primary_action: @composer.Send(available=false),
            },
          }
        },
      )
    }
  }
}

///|
fn submit_command_result(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  identity : @composer.Identity,
  id : String,
  text : String,
  choice : @composer.FollowupChoice?,
) -> (@cmd.Cmd, Model) {
  guard model.accepts_composer_action(identity) else {
    return (@cmd.none, model)
  }
  let owner = identity.owner
  match owner {
    @interop.Host(key) => {
      guard model.find_conversation(key.channel, key.session) is Some(conv) else {
        return (@cmd.none, model)
      }
      let target = match choice {
        Some(@composer.QueueNext) =>
          model.override_followup_behavior(FollowupQueue)
        // A command result has no queued row to send now; it joins the
        // running turn as soon as it can, like a steer.
        Some(@composer.SteerNow | @composer.SendNow) =>
          model.override_followup_behavior(FollowupSteer)
        None => model
      }
      let (command, next) = send_shell_result(
        dispatch,
        target,
        conv,
        text,
        recover=false,
      )
      let next = next.override_followup_behavior(model.followup_behavior())
      let accepted = next
        .find_conversation(key.channel, key.session)
        .map_or(false, c => c.task != text && c.task == conv.task)
      // A declined handoff restores the original root draft; the composer owns
      // recovery of this independent result.
      let accepted = accepted &&
        next.submission_sequence != model.submission_sequence
      (
        @cmd.batch([
          command,
          dispatch(
            ComposerCommandResult(@composer.Settled(owner, id, accepted)),
          ),
        ]),
        next,
      )
    }
  }
}

///|
/// A recovered result is a new message, never a replacement for a queued item.
fn recover_command_result(
  model : Model,
  identity : @composer.Identity,
) -> (@cmd.Cmd, Model) {
  guard model.accepts_composer_action(identity) else {
    return (@cmd.none, model)
  }
  match identity.owner {
    @interop.Host(key) => {
      guard model.find_conversation(key.channel, key.session) is Some(conv) else {
        return (@cmd.none, model)
      }
      let queue_edit = match conv.queue_edit {
        Some(Saving(id~, run_id~, ..) | SavingDetached(id~, run_id~)) =>
          Some(SavingDetached(id~, run_id~))
        _ => None
      }
      (@cmd.none, model.replace_conversation({ ..conv, queue_edit, }))
    }
  }
}
