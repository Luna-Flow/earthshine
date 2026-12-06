///|
/// A workspace-relative file name, independent of the selected conversation.
pub struct PreviewOpenArgs {
  path : String
}

///|
pub impl FromJson for PreviewOpenArgs with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "preview_open arguments")
  let file = object.required_string("path")
  guard !file.is_blank() &&
    !file.has_prefix("/") &&
    !file.contains("\\") &&
    !file.contains("://") &&
    !(file is [_, ':', ..]) &&
    !file.contains("\u0000") &&
    !file.split("/").any(part => part == "..") else {
    raise JsonDecodeError(
      (
        path.add_key("path"),
        "expected a workspace-relative file path using forward slashes",
      ),
    )
  }
  { path: file, }
}

///|
/// A request to show one workspace file in a conversation's preview panel.
#derive(Debug, Eq)
pub(all) struct PreviewOpenRequest {
  session : String
  workspace : String
  path : String
}

///|
pub impl FromJson for PreviewOpenRequest with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "preview open request")
  let args : PreviewOpenArgs = @json.from_json(json, path~)
  {
    session: object.required_string("session"),
    workspace: object.required_string("workspace"),
    path: args.path,
  }
}

///|
pub impl ToJson for PreviewOpenRequest with fn to_json(self) {
  {
    "session": Json(self.session),
    "workspace": Json(self.workspace),
    "path": Json(self.path),
  }
}

///|
pub extend PreviewOpenRequest with ToJson::{to_json}
