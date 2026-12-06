///|
/// Import an Earthshine conversation export: `text` is the export file's JSON
/// text.
#derive(Debug, Eq)
pub(all) struct SessionImportPayload {
  text : String
  workspace : String
  worktree_of : String?
}

///|
/// Carry diagnostics through native and remote transports without redaction.
pub(all) enum SessionImportReply {
  Success(String)
  Failed(String)
}

///|
pub extend SessionImportPayload with ToJson::{to_json}

///|
pub extend SessionImportReply with ToJson::{to_json}

///|
/// A missing or null worktree source means workspace placement. Other fields
/// are required; malformed optional values are rejected, extra fields ignored.
pub impl FromJson for SessionImportPayload with fn from_json(json, path) {
  let obj = JsonObject::decode(json, path, "session import request")
  {
    text: obj.required_string("text"),
    workspace: obj.required_string("workspace"),
    worktree_of: obj.optional_string("worktree_of"),
  }
}

///|
pub impl ToJson for SessionImportPayload with fn to_json(self) {
  {
    "text": self.text,
    "workspace": self.workspace,
    "worktree_of": self.worktree_of.map_or(Json::null(), value => Json(value)),
  }
}

///|
pub impl FromJson for SessionImportReply with fn from_json(json, path) {
  let obj = JsonObject::decode(json, path, "session import reply")
  match obj.required_string("status") {
    "success" => Success(obj.required_string("session_id"))
    "failed" => Failed(obj.required_string("message"))
    _ =>
      raise JsonDecodeError((path.add_key("status"), "unknown import status"))
  }
}

///|
pub impl ToJson for SessionImportReply with fn to_json(self) {
  match self {
    Success(session_id) => { "status": "success", "session_id": session_id }
    Failed(message) => { "status": "failed", "message": message }
  }
}
