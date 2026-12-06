// The skills calls the root makes for itself. Browsing the registry and
// changing a library belong to the Skills page (`frontend/skills`); the
// composer's libraries and the management page's selected library are separate
// readers. Each reply updates only the readers that own its target.

///|
fn Model::skills_library_choices(self : Model) -> Array[@skills.LibraryChoice] {
  let choices : Array[@skills.LibraryChoice] = []
  if self.devices.any(device => device.channel is Local) {
    let available = self.device_state(Local) is Some({ bridge: Connected, .. })
    choices.push({ library: Host(Local), name: None, available, })
  }
  for device in self.console.roster {
    let channel = @interop.ChannelId::of_device(device.id)
    guard channel is Remote(_) else { continue }
    let available = self.device_state(channel)
      is Some({ bridge: Connected, .. })
    choices.push({ library: Host(channel), name: Some(device.name), available, })
  }
  choices
}

///|
/// Refresh the local skills library's contents.
fn fetch_installed_skills(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
) -> @cmd.Cmd {
  let dispatch = dispatch.map((msg : DeviceMsg) => FromDevice(channel, msg))
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let (items, builtin_errors) = try {
        let reply = @interop.bridge_request(
          channel,
          @commands.skills_installed,
          @protocol.EmptyPayload::NoPayload,
        )
        let items = @skills.installed_from_reply(reply)
        let builtin_errors = match reply {
          InstalledSkills(_, builtin_errors~) => builtin_errors
          InstalledSkillsError(_) => []
        }
        (items, builtin_errors)
      } catch {
        error => {
          scheduler.add(
            dispatch(InstalledSkillsFailed(@interop.bridge_error_text(error))),
          )
          return
        }
      }
      scheduler.add(dispatch(InstalledSkillsLoaded(items, builtin_errors~)))
    })
    |> ignore
  })
}

///|
/// Re-read the library a Skills page outcome names.
fn fetch_skills_library(
  dispatch : @cmd.Emit[Msg],
  library : @skills.Library,
) -> @cmd.Cmd {
  let Host(channel) = library
  fetch_installed_skills(dispatch, channel)
}

///|
/// Show the Skills page for the library the model selects: return a detail to
/// the list, let the page decide whether its catalog needs fetching, and
/// re-read the library, which is cheap and may have changed elsewhere.
fn open_skills_library(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> (@cmd.Cmd, Model) {
  let input = model.skills_input()
  let emit = dispatch.map(msg => Skills(msg))
  let (_, skills, _) = model.skills.handle(emit, @skills.BackToList, input)
  let (page_cmd, skills) = skills.opening(emit, input)
  (
    @cmd.batch([
      page_cmd,
      if input.available() {
        fetch_skills_library(dispatch, input.library)
      } else {
        @cmd.none
      },
    ]),
    { ..model, skills, },
  )
}
