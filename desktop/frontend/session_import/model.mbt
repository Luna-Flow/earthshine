///|
const DialogId = "session-import-dialog"

///|
#derive(Eq)
struct Model {
  generation : Int32
  content : Content?
}

///|
/// Imports stay within their origin: a host imports into one of its
/// workspaces.
#derive(Eq, Debug)
pub(all) struct Target {
  channel : @interop.ChannelId
  connection_generation : Int32
  workspace : String
  worktree_of : String?
}

///|
#derive(Eq)
priv struct Content {
  target : Target
  operation : Operation
}

///|
#derive(Eq)
priv enum Operation {
  Ready
  Reading
  Importing
  Failed(Failure)
}

///|
pub(all) enum Msg {
  Close
  PickFile
  Picked(Int32, Result[String?, Failure])
  Imported(Int32, Result[String, Failure])
}

///|
pub fn Model::Model() -> Model {
  { generation: 0, content: None, }
}

///|
pub fn Model::is_open(self : Model) -> Bool {
  self.content is Some(_)
}

///|
pub fn Model::open(self : Model, target : Target) -> (@cmd.Cmd, Model) {
  (
    @dialog.show(DialogId),
    {
      generation: self.generation + 1,
      content: Some({ target, operation: Ready, }),
    },
  )
}

///|
fn Operation::busy(self : Operation) -> Bool {
  self is (Reading | Importing)
}

///|
fn Msg::generation(self : Msg) -> Int32? {
  match self {
    Picked(g, _) | Imported(g, _) => Some(g)
    _ => None
  }
}

///|
pub fn Model::update(
  self : Model,
  emit : @cmd.Emit[Msg],
  msg : Msg,
) -> (@cmd.Cmd, Model, (Target, String)?) {
  guard self.content is Some(content) else { return (@cmd.none, self, None) }
  if msg.generation() is Some(g) && g != self.generation {
    return (@cmd.none, self, None)
  }
  let generation = self.generation + 1
  match msg {
    Close => (@dialog.close(DialogId), { ..self, content: None, }, None)
    PickFile if !content.operation.busy() =>
      (
        pick_file(generation, emit),
        { generation, content: Some({ ..content, operation: Reading, }), },
        None,
      )
    Picked(_, result) if content.operation is Reading =>
      match result {
        Ok(Some(text)) => self.import_text(emit, text)
        Ok(None) =>
          (
            @cmd.none,
            { ..self, content: Some({ ..content, operation: Ready, }), },
            None,
          )
        Err(message) =>
          (
            @cmd.none,
            {
              ..self,
              content: Some({ ..content, operation: Failed(message), }),
            },
            None,
          )
      }
    Imported(_, reply) if content.operation is Importing =>
      match reply {
        Ok(reply) =>
          (
            @dialog.close(DialogId),
            { ..self, content: None, },
            Some((content.target, reply)),
          )
        Err(message) =>
          (
            @cmd.none,
            {
              ..self,
              content: Some({ ..content, operation: Failed(message), }),
            },
            None,
          )
      }
    _ => (@cmd.none, self, None)
  }
}

///|
fn Model::import_text(
  self : Model,
  emit : @cmd.Emit[Msg],
  text : String,
) -> (@cmd.Cmd, Model, (Target, String)?) {
  guard self.content is Some(content) else { return (@cmd.none, self, None) }
  let generation = self.generation + 1
  (
    import_text(content.target, text, generation, emit),
    { generation, content: Some({ ..content, operation: Importing, }), },
    None,
  )
}
