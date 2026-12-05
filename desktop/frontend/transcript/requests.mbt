// A durable session's requests to its person (see the engine's `luna_tool`
// task tools): a question (`ask`), a refusal naming what blocks the goal
// (`decline`), or a smaller or different scope (`rescope`). Each is a node of
// the session's task graph with a stable id; its tool result's brief is
// `request <id>`. The person answers accept, decline or cancel, and the engine
// records the answer as a runtime notice whose first line names the request.
// The transcript reads both from the durable record, so a request answered
// from another client or the TUI shows as answered here too.

///|
/// The label request-answer notices carry in the transcript.
pub const RequestNoticeLabel : String = "request"

///|
/// Which tool raised a request.
#derive(Eq, @debug.Debug)
pub(all) enum RequestKind {
  Ask
  Decline
  Rescope
}

///|
/// What a request asks of the person: `text` is the question, the constraint
/// a refusal names, or the proposed scope; `options` are the question's
/// choices or the refusal's alternatives.
#derive(Eq, @debug.Debug)
pub(all) struct RequestCard {
  id : String
  kind : RequestKind
  text : String
  options : Array[String]
}

///|
fn strings_field(fields : Map[String, Json], key : String) -> Array[String] {
  match fields.get(key) {
    Some(Array(items)) =>
      items.filter_map(item => {
        match item {
          String(text) if !text.is_blank() => Some(text)
          _ => None
        }
      })
    Some(String(text)) if !text.is_blank() => [text]
    _ => []
  }
}

///|
/// The request a tool call raised, once the engine accepted it. A refused
/// call (missing argument, a task not held) stays an ordinary call, and so
/// does one still waiting for its result: it has no id yet.
pub fn ToolCall::request_card(self : ToolCall) -> RequestCard? {
  let (kind, text_key, options_key) : (RequestKind, String, String?) = match
    self.name {
    "ask" => (Ask, "question", Some("options"))
    "decline" => (Decline, "constraint", Some("alternatives"))
    "rescope" => (Rescope, "proposal", None)
    _ => return None
  }
  guard self.outcome is Done(is_error=false, brief=Some(brief), ..) &&
    brief.strip_prefix("request ") is Some(id) &&
    !id.is_blank() else {
    return None
  }
  guard self.arguments is Some(arguments) else { return None }
  let parsed = @json.parse(arguments) catch { _ => return None }
  guard parsed is Object(fields) && fields.get(text_key) is Some(String(text)) else {
    return None
  }
  let options = match options_key {
    Some(key) => strings_field(fields, key)
    None => []
  }
  Some({ id: id.trim().to_owned(), kind, text, options, })
}

///|
/// The answer a request-answer notice reports, if `item` is one.
pub fn TranscriptItem::request_answer(
  self : TranscriptItem,
) -> (String, @protocol.RequestAnswer)? {
  match self.kind {
    Notice(label~, body=Some(body), ..) if label == RequestNoticeLabel =>
      @protocol.parse_request_answer(body)
    _ => None
  }
}

///|
/// Every answered request in `items`, by id. The first answer stands: the
/// engine refuses a second one, so a later notice for the same id cannot
/// exist in a sound record.
pub fn answered_requests(
  items : Array[TranscriptItem],
) -> Map[String, @protocol.RequestAnswer] {
  let answered : Map[String, @protocol.RequestAnswer] = Map([])
  for item in items {
    if item.request_answer() is Some((id, answer)) && !answered.contains(id) {
      answered[id] = answer
    }
  }
  answered
}
