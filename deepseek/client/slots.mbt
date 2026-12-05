///|
/// How a model request that held a slot ended, as its endpoint's limiter
/// learns from it.
#derive(Eq, Debug)
pub(all) enum SlotOutcome {
  /// The response arrived whole.
  Succeeded
  /// The endpoint refused it for too many requests: HTTP 429, or a refusal
  /// that says there are too many concurrent requests.
  TooMany
  /// Any other failure; it neither grows nor shrinks the limit.
  Failed
  /// It was cancelled, or how it ended is unknown.
  Abandoned
}

///|
/// A slot one request holds. `release` gives it back with how the request
/// ended; it is called exactly once.
pub(all) struct SlotHold {
  release : async (SlotOutcome) -> Unit
}

///|
/// Why a request waits for a slot: its endpoint, the endpoint's current
/// limit, how many slots are in use, and how many requests wait before it.
#derive(Eq, Debug)
pub(all) struct SlotWait {
  endpoint : String
  limit : Int32
  in_use : Int32
  ahead : Int32
}

///|
/// The per-endpoint slots every model request of this process takes before
/// it is sent: `acquire(api_url, on_wait)` returns once the request may go,
/// telling `on_wait` why it waits whenever that changes.
pub(all) struct RequestSlots {
  acquire : async (String, (SlotWait) -> Unit) -> SlotHold
}

///|
let installed_slots : Ref[RequestSlots?] = { val: None, }

///|
/// Route every model request of this process through `slots`, or through
/// none with `None` (the default).
pub fn install_request_slots(slots : RequestSlots?) -> Unit {
  installed_slots.val = slots
}

///|
/// The URL a client for `model` sends to: `api_url`, or the model's default
/// endpoint.
pub fn endpoint_url(model : @deepseek.Model, api_url? : String) -> String {
  api_url.unwrap_or(default_api_url_for_model(model))
}

///|
/// What the limiter learns from `error`, raised by one attempt.
fn slot_outcome(error : Error) -> SlotOutcome {
  match error {
    HttpStatusError(429, _) => TooMany
    HttpStatusError(_, body) if body.to_lower().contains("too many concurrent") =>
      TooMany
    _ => if @async.is_being_cancelled() { Abandoned } else { Failed }
  }
}

///|
/// Run one attempt while holding a slot on this client's endpoint, when
/// slots are installed. Waiting for the slot is not an attempt: it spends
/// none of the retry budget.
async fn[T] Client::with_slot(
  self : Client,
  attempt : async () -> T,
  on_wait : (SlotWait) -> Unit,
) -> T {
  guard installed_slots.val is Some(slots) else { return attempt() }
  let hold = (slots.acquire)(self.api_url, on_wait)
  // Every way out gives the slot back once; one cut short is abandoned.
  let released = Ref(false)
  errdefer (if !released.val {
    @async.protect_from_cancel(() => (hold.release)(Abandoned))
  })
  let result : Result[T, Error] = Ok(attempt()) catch { error => Err(error) }
  released.val = true
  match result {
    Ok(value) => {
      @async.protect_from_cancel(() => (hold.release)(Succeeded))
      value
    }
    Err(error) => {
      let outcome = slot_outcome(error)
      @async.protect_from_cancel(() => (hold.release)(outcome))
      raise error
    }
  }
}
