///|
#derive(Eq)
pub(all) enum RouteError {
  OutsideApplication
  InvalidRoute
}

///|
fn decode_segment(part : StringView) -> String? {
  guard !part.any(ch => ch == '\\' || ch == '?' || ch == '#') else {
    return None
  }
  let decoded = @percent.decode(part) catch { _ => return None }
  guard !decoded.is_empty() &&
    decoded != "." &&
    decoded != ".." &&
    !decoded.any(ch => ch.is_control()) else {
    return None
  }
  Some(decoded)
}

///|
/// Pathnames served by the application document, valid or not. Anything else
/// is outside the application, such as the bundle's own resources.
pub fn is_application_path(path : String) -> Bool {
  path.has_prefix("/device/")
}

///|
/// Identify the device even when the remainder is an invalid application
/// target. None means that the pathname has no valid device identity.
pub fn device(path : String) -> String? {
  guard path.has_prefix("/device/") else { return None }
  path.split("/").drop(2).next().bind(decode_segment)
}

///|
/// Parse an application pathname, not a full URL. Reserved characters in
/// identities must be percent-encoded; query and fragment belong to the caller.
pub fn parse(path : String) -> Result[Location, RouteError] {
  guard is_application_path(path) else { return Err(OutsideApplication) }
  guard !path.any(ch => ch == '\\' || ch == '?' || ch == '#' || ch.is_control()) else {
    return Err(InvalidRoute)
  }
  let parts : Array[String] = []
  for part in path.split("/").drop(2) {
    guard decode_segment(part) is Some(decoded) else {
      return Err(InvalidRoute)
    }
    parts.push(decoded)
  }
  guard parts is [device, .. rest] else { return Err(InvalidRoute) }
  let target = match rest {
    ["chat"] => Chat
    ["chat", "new"] => ChatNew
    ["chat", "session", id] => Session(id)
    ["chat", "draft", id] => ChatDraft(id)
    ["codex"] => Codex
    ["codex", "new"] => CodexNew
    ["codex", "thread", id] => Thread(id)
    ["codex", "draft", id] => CodexDraft(id)
    _ => return Err(InvalidRoute)
  }
  Ok({ device: Some(device), target, })
}

///|
/// Entering a device opens its Chat page.
pub fn device_entry_path(device : String) -> String {
  "/device/\{@percent.encode(device)}/chat"
}

///|
/// Encode a work destination.
pub fn Location::path(self : Location) -> String? {
  guard self.device is Some(device) else { return None }
  let suffix = match self.target {
    Chat => "chat"
    ChatNew => "chat/new"
    Session(id) => "chat/session/\{@percent.encode(id)}"
    ChatDraft(id) => "chat/draft/\{@percent.encode(id)}"
    Codex => "codex"
    CodexNew => "codex/new"
    Thread(id) => "codex/thread/\{@percent.encode(id)}"
    CodexDraft(id) => "codex/draft/\{@percent.encode(id)}"
  }
  Some("/device/\{@percent.encode(device)}/\{suffix}")
}
