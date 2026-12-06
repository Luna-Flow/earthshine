// Keep language providers and Viewer projections independent of transport.

///|
fn MoonIdeModelProjection::is_current(
  self : MoonIdeModelProjection,
  model : @model.TextModel,
) -> Bool {
  !model.is_disposed() && moon_ide_model_projection(model) == Some(self)
}

///|
fn language_request_failure(
  error : Error,
  from_bridge : (@interop.BridgeProblem) -> Failure,
) -> Failure {
  match error {
    SourceError(failure) => failure
    _ => from_bridge(@interop.bridge_problem(error))
  }
}

///|
async fn[Payload : ToJson, Reply : FromJson] request_moonide(
  context : NavigationContext,
  command : @commands.Command[Payload, Reply],
  payload : Payload,
) -> Reply {
  let Host(owner) = context.owner
  @interop.bridge_request(owner.channel, command, payload)
}

///|
async fn MoonIdeModelProjection::locations(
  self : MoonIdeModelProjection,
  operation : String,
  line : Int32,
  column : Int32,
) -> Array[@language.Location] {
  let payload : @protocol.MoonIdeNavigationPayload = {
    session: self.context.owner.session(),
    root: self.context.root.path,
    path: self.path,
    line,
    column,
  }
  let Host(owner) = self.context.owner
  request_moon_ide_locations(
    owner.channel,
    if operation == "definition" {
      @commands.moonide_definition
    } else {
      @commands.moonide_references
    },
    payload,
  )
}

///|
priv struct SourceCodeLens {
  range : @protocol.LspRange
  title : String
  position : @protocol.LspPosition
  locations : Array[@language.Location]?
}

///|
async fn MoonIdeModelProjection::code_lenses(
  self : MoonIdeModelProjection,
) -> Array[SourceCodeLens] {
  let payload : @protocol.MoonIdeCodeLensPayload = {
    session: self.context.owner.session(),
    root: self.context.root.path,
    path: self.path,
  }
  let Host(owner) = self.context.owner
  let reply : @protocol.MoonIdeCodeLensReply = @interop.bridge_request(
    owner.channel,
    @commands.moonide_codelens,
    payload,
  )
  reply.lenses.map(lens => {
    let (position, locations) = match lens.action {
      Outside(position~) => (position, None)
      Local(position~, locations~) =>
        (
          position,
          Some(
            MoonIdeProjection::{
              reply: { locations, },
              channel: owner.channel,
            }.to_viewer(),
          ),
        )
    }
    { range: lens.range, title: lens.title, position, locations, }
  })
}
