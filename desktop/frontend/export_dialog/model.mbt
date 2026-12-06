///|
/// Each opening captures its source and advances a generation. Late replies
/// from a dismissed dialog cannot overwrite a later conversation's dialog.
#derive(Eq)
struct Model {
  id_prefix : String
  generation : Int32
  visible : Bool
  content : Content?
}

///|
/// The conversation to export and the host that owns it.
#derive(Eq)
priv struct Content {
  channel : @interop.ChannelId
  source : @protocol.SessionExportPayload
  operation : Operation
}

///|
#derive(Eq)
priv enum Operation {
  Ready
  Downloading
  Saved(path~ : String, opened~ : Bool)
  Failed(Failure)
}

///|
pub(all) enum Msg {
  Close
  Download
  Downloaded(generation~ : Int32, Result[@protocol.SessionExportReply, Failure])
}

///|
pub fn Model::Model(id_prefix~ : String = "conversation-export") -> Model {
  { id_prefix, generation: 0, visible: false, content: None, }
}

///|
pub fn Model::open(
  self : Model,
  source : @protocol.SessionExportPayload,
  channel~ : @interop.ChannelId = Local,
) -> (@cmd.Cmd, Model) {
  (
    @dialog.show(self.id_prefix + "-dialog"),
    {
      ..self,
      generation: self.generation + 1,
      visible: true,
      content: Some({ channel, source, operation: Ready, }),
    },
  )
}

///|
fn Model::showing(self : Model, content : Content) -> Model {
  { ..self, content: Some(content), }
}

///|
pub fn Model::update(
  self : Model,
  emit : @cmd.Emit[Msg],
  msg : Msg,
  desktop~ : Bool = true,
) -> (@cmd.Cmd, Model) {
  guard self.content is Some(content) else { return (@cmd.none, self) }
  match msg {
    Close =>
      (
        @dialog.close(self.id_prefix + "-dialog"),
        { ..self, visible: false, content: None, },
      )
    Download if !(content.operation is Downloading) =>
      (
        self.download(emit, content, desktop~),
        self.showing({ ..content, operation: Downloading, }),
      )
    Downloaded(generation~, result) if generation == self.generation &&
      content.operation is Downloading => {
      let operation = match result {
        Ok({ path: Some(path), opened, }) => Saved(path~, opened~)
        Ok({ path: None, .. }) => Ready
        Err(message) => Failed(message)
      }
      (@cmd.none, self.showing({ ..content, operation, }))
    }
    _ => (@cmd.none, self)
  }
}

///|
/// Native browser panels must hide while this modal owns the screen.
pub fn Model::is_open(self : Model) -> Bool {
  self.visible
}
