///|
/// Addressable surfaces. Draft identities belong to this running client;
/// durable identities can be resolved after refresh. No content lives here.
#derive(Eq)
pub(all) enum Target {
  Chat
  ChatNew
  Session(String)
  ChatDraft(String)
  Codex
  CodexNew
  Thread(String)
  CodexDraft(String)
}

///|
#derive(Eq)
pub(all) struct Location {
  device : String?
  target : Target
}
