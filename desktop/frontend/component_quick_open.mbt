// Shell half of unified Quick Open. The palette owns its query, rows, and
// Host search cache; this file owns the three things that are the shell's:
// which conversation and editor tabs it searches, whether it may open at all,
// and where an accepted row lands.

///|
/// Project the focused conversation and its open editor tabs into the palette.
/// The projection is read-only. A Host conversation supplies its directory
/// placement. Home and other surfaces without one have no palette input.
fn Model::quick_open_input(self : Model) -> @quick_open.Input? {
  guard self.active_checkout() is Some(active) else { return None }
  Some(
    @quick_open.Input(
      owner=active.owner,
      root=active.placement.bind(placement => placement.checkout_root()),
      open_files=self.live_editor_files(),
      active_file=self.active_workspace_file(),
    ),
  )
}

///|
/// The palette input when the shortcut may open it. Another modal or a lost
/// bridge already owns the screen, and the palette would render over it with
/// no way back. Callers
/// still ask the input whether it `supports` the requested provider.
fn Model::quick_open_target(self : Model) -> @quick_open.Input? {
  guard self.project_picker is None &&
    self.archive_confirm is None &&
    !(self.delete_confirm is Open(_)) &&
    !self.self_update.confirming_restart() &&
    !(self.bridge_state() is BridgeLost(_)) else {
    return None
  }
  self.quick_open_input()
}

///|
/// Answer the shortcut.
fn open_quick_open(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  provider : @quick_open.Provider,
) -> (@cmd.Cmd, Model) {
  guard model.quick_open_target() is Some(input) && input.supports(provider) else {
    return (@cmd.none, model)
  }
  let (cmd, quick_open) = model.quick_open.open(
    dispatch.map(msg => QuickOpen(msg)),
    input,
    provider,
  )
  (cmd, { ..model, quick_open, })
}

///|
/// Route one palette message and ask the host to classify an accepted row.
/// The palette closes now; the resolved reply opens the appropriate viewer.
fn update_quick_open(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  msg : @quick_open.Msg,
) -> (@cmd.Cmd, Model) {
  // The palette searches one checkout. With none on screen it has no owner to
  // answer for, so it closes rather than resolving the message against a
  // conversation or task that is gone.
  guard model.quick_open_input() is Some(input) else {
    let (cmd, quick_open) = model.quick_open.close()
    return (cmd, { ..model, quick_open, })
  }
  let (cmd, quick_open, accepted) = model.quick_open.handle(
    dispatch.map(msg => QuickOpen(msg)),
    msg,
    input,
  )
  let model = { ..model, quick_open, }
  guard accepted is Some(target) else { return (cmd, model) }
  // Settings and catalog surfaces return to Chat because they have no editor.
  // Codex keeps its owning surface so the editor resolves the accepted row
  // against that task's checkout instead of the hidden Earthshine conversation.
  let screen = if model.screen is Codex { Screen::Codex } else { Chat }
  let (open_cmd, model) = request_open_path(
    dispatch,
    { ..model, screen, },
    target.path,
    target.range,
  )
  (@cmd.batch([cmd, open_cmd]), model)
}
