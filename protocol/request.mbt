// A session's requests to its person: a question (`ask`), a refusal with the
// constraint and the alternatives (`decline`), or a smaller or different
// scope (`rescope`). Each is a node of the session's task graph with a stable
// id such as `r1`; the person answers it with `answer_request`, and the engine
// tells the session the decision in a runtime notice whose first line is
// `request_answer_line`. The notice is the durable record every client reads
// to learn that a request was answered, wherever the answer came from.

///|
/// The person's answer to a session's request.
#derive(Eq, Debug)
pub(all) enum RequestAnswer {
  Accept
  Decline
  Cancel
}

///|
/// The answer as the wire spells it.
pub fn RequestAnswer::wire(self : RequestAnswer) -> String {
  match self {
    Accept => "accept"
    Decline => "decline"
    Cancel => "cancel"
  }
}

///|
/// Read an answer back from its wire spelling.
pub fn RequestAnswer::from_wire(text : String) -> RequestAnswer? {
  match text {
    "accept" => Some(Accept)
    "decline" => Some(Decline)
    "cancel" => Some(Cancel)
    _ => None
  }
}

///|
fn RequestAnswer::past(self : RequestAnswer) -> String {
  match self {
    Accept => "accepted"
    Decline => "declined"
    Cancel => "cancelled"
  }
}

///|
/// The first line of the runtime notice that tells a session how its request
/// `id` was answered, e.g. `[request r1 accepted]`.
pub fn request_answer_line(id : String, answer : RequestAnswer) -> String {
  "[request \{id} \{answer.past()}]"
}

///|
/// The request id and answer a runtime notice reports, when its first line is
/// a `request_answer_line`.
pub fn parse_request_answer(notice : String) -> (String, RequestAnswer)? {
  let first = match notice.split("\n").next() {
    Some(line) => line.to_owned()
    None => return None
  }
  guard first.strip_prefix("[request ") is Some(rest) &&
    rest.strip_suffix("]") is Some(body) else {
    return None
  }
  let words = body.split(" ").map(word => word.to_owned()).collect()
  guard words is [id, past] && !id.is_empty() else { return None }
  let answer : RequestAnswer = match past {
    "accepted" => Accept
    "declined" => Decline
    "cancelled" => Cancel
    _ => return None
  }
  Some((id, answer))
}
