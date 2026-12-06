///|
/// UI ownership is independent of the host transport: a conversation belongs
/// to one session on one host channel.
#derive(Eq, Hash, Debug)
pub(all) enum ConversationIdentity {
  Host(ConversationKey)
}

///|
pub fn ConversationIdentity::host(
  self : ConversationIdentity,
) -> ConversationKey? {
  match self {
    Host(key) => Some(key)
  }
}

///|
pub fn ConversationIdentity::session(self : ConversationIdentity) -> String {
  match self {
    Host(key) => key.session
  }
}

///|
pub fn ConversationIdentity::key(self : ConversationIdentity) -> String {
  match self {
    Host(key) => "host:\{key.channel.uri_authority()}:\{key.session}"
  }
}
