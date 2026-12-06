///|
priv suberror SourceError {
  SourceError(Failure)
}

///|
async fn read_source(
  owner : @interop.ConversationIdentity,
  path : @common.Uri,
) -> @protocol.ReadFileReply {
  let Host(owner) = owner
  guard @resource.belongs_to(path, owner.channel) else {
    raise SourceError(HostFileOwnerChanged)
  }
  @interop.bridge_request(owner.channel, @commands.fs_read_file, {
    max_bytes: None,
    path: path.path,
    root: None,
  }) catch {
    error => raise SourceError(Bridge(@interop.bridge_problem(error)))
  }
}

///|
async fn read_directory_source(
  owner : @interop.ConversationIdentity,
  root : @common.Uri,
  path : @pathx.Relative,
) -> @protocol.ReadDirReply {
  let Host(owner) = owner
  guard @resource.belongs_to(root, owner.channel) else {
    raise SourceError(HostDirectoryOwnerChanged)
  }
  @interop.bridge_request(owner.channel, @commands.fs_read_directory, {
    path: @resource.join_relative(root, path).path,
  }) catch {
    error => raise SourceError(Bridge(@interop.bridge_problem(error)))
  }
}

///|
/// Review reads use the host's typed review contracts on the owner's channel.
async fn[Payload : ToJson, Reply : FromJson] read_review_source(
  owner : @interop.ConversationIdentity,
  command : @commands.Command[Payload, Reply],
  payload : Payload,
) -> Reply {
  let Host(owner) = owner
  @interop.bridge_request(owner.channel, command, payload)
}

///|
fn review_error_text(error : Error, locale : @i18n.Locale) -> String {
  match error {
    SourceError(failure) => failure.text(locale)
    _ => @interop.bridge_error_text(error)
  }
}
