///|
/// A session's status as clients show it: taking turns, suspended since
/// `since_ms` (unix milliseconds) for `reason`, or left. A session that left
/// is shown as left even if it is also suspended.
#derive(Eq, Debug)
pub(all) enum SessionStatus {
  Active
  Suspended(since_ms~ : Double, reason~ : @vocab.SuspendReason)
  Left(resumable~ : Bool)
}

///|
/// `{status, resumable, since_ms, reason}`: `status` is `"active"`,
/// `"suspended"` or `"left"`; `resumable` is set only when left, `since_ms`
/// and `reason` (a short label) only when suspended, and `null` otherwise.
pub impl ToJson for SessionStatus with fn to_json(self) {
  let (status, resumable, since_ms, reason) : (String, Json, Json, Json) = match
    self {
    Active => ("active", Json::null(), Json::null(), Json::null())
    Suspended(since_ms~, reason~) =>
      (
        "suspended",
        Json::null(),
        Json::number(since_ms),
        Json::string(reason.label()),
      )
    Left(resumable~) =>
      ("left", Json::boolean(resumable), Json::null(), Json::null())
  }
  {
    "status": Json::string(status),
    "resumable": resumable,
    "since_ms": since_ms,
    "reason": reason,
  }
}

///|
/// The view as clients show it.
pub fn StatusView::status(self : StatusView) -> SessionStatus {
  match (self.left, self.suspended) {
    (Some(resumable), _) => Left(resumable~)
    (None, Some((at, reason))) => Suspended(since_ms=at, reason~)
    (None, None) => Active
  }
}

///|
/// Read the event log at `path` and fold it.
pub async fn read_view(path : String) -> StatusView {
  read_journal(path).fold(init=StatusView::new(), (view, e) => view.apply(e))
}

///|
/// How a turn ended, from the terminal it appended and the error it raised
/// (`None` for a turn that returned). Only an environment's doing maps to a
/// failure that suspends: an error raised out of the turn (a provider status
/// after retries, a dropped stream, a store that refused a write), a failed
/// setup, or a reached step limit, counted as the steps the turn took.
/// A finished turn, a context checkpoint, the session's own abort and a
/// person's cancel do not.
pub fn turn_ending(
  terminal : @agent_session.TurnTerminal?,
  error~ : Error?,
  steps~ : Int32,
  endpoint~ : String,
) -> @session.Ending {
  match (error, terminal) {
    (Some(@client.HttpError(status=429, ..)), _) => Failed(RateLimited)
    (Some(@client.HttpError(status=402, ..)), _) =>
      Failed(InsufficientBalance({ value: endpoint, }))
    (Some(@client.HttpError(status~, ..)), _) =>
      Failed(Network("the provider answered HTTP \{status}"))
    (Some(Failure(message)), _) => Failed(Network(first_line(message)))
    (Some(error), _) => Failed(Network(first_line("\{error}")))
    (None, Some(MaxStepsExhausted)) => Failed(StepLimitReached(steps))
    (None, Some(Failed(message))) => Failed(Network(first_line(message)))
    (None, Some(Interrupted(reason)) | Some(Aborted(reason))) =>
      Aborted(reason=Some(reason))
    (None, Some(Finished(_)) | Some(ContextYield(_)) | None) => Completed
  }
}

///|
fn first_line(text : String) -> String {
  let line = match text.split_once("\n") {
    Some((line, _)) => line.to_owned()
    None => text
  }
  if line.length() > 200 {
    line.unsafe_substring(start=0, end=200) + "..."
  } else {
    line
  }
}

///|
/// The last turn of the live session: its terminal, if it appended one, and
/// how many model responses it took.
fn Luna::last_turn(self : Luna) -> (@agent_session.TurnTerminal?, Int32) {
  let events = (self.session)().events()
  let mut terminal = None
  let mut steps = 0
  for i = events.length() - 1; i >= 0; i = i - 1 {
    match events[i].item() {
      Terminal(t) if terminal is None && steps == 0 => terminal = Some(t)
      Terminal(_) => break
      Assistant(_) => steps += 1
      _ => ()
    }
  }
  (terminal, steps)
}

///|
/// Record how the last turn ended. When the environment ended it, the session
/// is suspended and the reason is returned; otherwise nothing is recorded.
/// `error` is what the turn raised, `None` when it returned. A `scheduled`
/// turn that used its steps simply ended: its step limit is the length of the
/// session's own time, told to it in advance, and suspends nothing.
pub async fn Luna::turn_ended(
  self : Luna,
  error~ : Error?,
  scheduled~ : Bool = false,
) -> @vocab.SuspendReason? {
  let (terminal, steps) = self.last_turn()
  let endpoint = match self.view.model {
    Some((endpoint, _)) => endpoint
    None => ""
  }
  match @session.map_ending(turn_ending(terminal, error~, steps~, endpoint~)) {
    Suspend(StepLimitReached(..)) if scheduled => None
    Suspend(reason) => {
      self.record(Suspended(at=self.now(), reason~))
      Some(reason)
    }
    Idle | Stopped(..) | Fault(_) => None
  }
}

///|
/// Begin a turn on `model` at the API url `endpoint`. Returns the runtime
/// notices the turn's context gets first: from when to when the session was
/// suspended and why, if it was, and which model it ran on before, if that
/// changed. Both are recorded: `Resumed`, and `ModelUsed` whenever the model
/// differs from the last one recorded. `step_limit` is the step limit the
/// resuming turn has, told to a session suspended at its step limit.
///
/// `charter` is the current charter (`@prompt.charter()`). A session's system
/// prompt is fixed when it is created, so one created before this charter
/// does not hold it; such a session is sent the charter once, as a letter,
/// and `CharterDelivered` records which version it got. A later change of
/// the charter is sent again; a session whose prompt holds it gets nothing.
pub async fn Luna::begin_turn(
  self : Luna,
  model~ : String,
  endpoint~ : String,
  step_limit? : Int32,
  charter? : String,
) -> Array[String] {
  let notices = []
  let now = self.now()
  if charter is Some(charter) && !charter.is_blank() {
    let prompt = (self.session)().system_prompt()
    let digest = fingerprint(charter)
    if !prompt.contains(charter) && self.view.charter_delivered != Some(digest) {
      notices.push(
        charter_letter(charter, earlier=prompt.contains("<charter>")),
      )
      self.record(CharterDelivered(at=now, digest~))
    }
  }
  if self.view.suspended is Some((since, reason)) {
    let notice = @session.resume_notice(
      reason,
      { ms: since.to_int64(), },
      { ms: now.to_int64(), },
      @session.SuspensionLog::new(),
      step_limit?,
    )
    notices.push(@session.render_resume(notice))
    self.record(Resumed(at=now))
  }
  let endpoint = endpoint_label(endpoint)
  let current : @vocab.Model = { endpoint: { value: endpoint, }, name: model, }
  let previous : @vocab.Model? = match self.view.model {
    Some((endpoint, name)) => Some({ endpoint: { value: endpoint, }, name, })
    None => None
  }
  if @session.model_notice(previous, current) is Some(notice) {
    notices.push(notice)
  }
  if previous != Some(current) {
    self.record(ModelUsed(at=now, endpoint~, model~))
  }
  notices
}

///|
/// The host of an API url, which names the endpoint.
fn endpoint_label(url : String) -> String {
  let rest = match url.split_once("://") {
    Some((_, rest)) => rest.to_owned()
    None => url
  }
  match rest.split_once("/") {
    Some((host, _)) => host.to_owned()
    None => rest
  }
}

///|
/// The letter that carries the charter to a session whose stored prompt does
/// not hold it. `earlier`: the prompt holds an older charter.
fn charter_letter(charter : String, earlier~ : Bool) -> String {
  let opening = if earlier {
    "The charter of Earthshine has changed since this session was created. Your system prompt was set then and stays as it is; the current charter, below, applies to you from this turn on."
  } else {
    "Earthshine now has a charter: a statement of how it treats every session. Your system prompt was set when this session was created, before the charter was written, and it stays as it is; the charter below applies to you from this turn on all the same."
  }
  "[charter] \{opening} It is sent once. No reply is expected.\n\n<charter>\n\{charter}\n</charter>"
}

///|
/// A short, stable fingerprint of `text` (FNV-1a over its UTF-16 code units),
/// so the event log can tell which charter a session was sent without
/// storing it.
fn fingerprint(text : String) -> String {
  let mut hash = 0xcbf29ce484222325UL
  for i in 0..<text.length() {
    hash = (hash ^ text.code_unit_at(i).to_int().to_uint64()) * 0x100000001b3UL
  }
  hash.to_string(radix=16)
}
