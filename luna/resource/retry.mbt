///|
/// Retry numbers: how many attempts in all, the first backoff ceiling, and
/// the cap it doubles up to. Placeholders until an experiment sets them.
#derive(Eq, Debug)
pub(all) struct RetryParams {
  attempts : Int32
  base : @vocab.Span
  cap : @vocab.Span
}

///|
/// What to do after a failed call.
#derive(Eq, Debug)
pub(all) enum RetryDecision {
  /// Call again after this long.
  RetryAfter(@vocab.Span)
  /// Stop retrying and put the session to sleep for this cause.
  Sleep(@vocab.SleepCause)
  /// The status is not an environment matter and retrying cannot help; the
  /// caller handles it as the call's own result.
  NotRetryable(status~ : Int32)
}

///|
/// Decides what follows a failed call. `attempt` counts from 0 for the call
/// that just failed; `attempts` in `params` is the total number of calls
/// allowed. `jitter` is in `0.0..=1.0` (clamped) and comes from the host.
///
/// - 402 sleeps at once with `BalanceExhausted(endpoint)`.
/// - 429 and 5xx retry with full jitter, `jitter * min(cap, base * 2^attempt)`,
///   never sooner than `retry_after`; after the last attempt they sleep with
///   `EnvironmentFailure`.
/// - Any other status is `NotRetryable`.
pub fn decide(
  params : RetryParams,
  endpoint : @vocab.EndpointId,
  attempt : Int32,
  status : Int32,
  retry_after : @vocab.Span?,
  jitter : Double,
) -> RetryDecision {
  if status == 402 {
    return Sleep(BalanceExhausted(endpoint~))
  }
  if status != 429 && !(status >= 500 && status < 600) {
    return NotRetryable(status~)
  }
  if attempt + 1 >= params.attempts {
    return Sleep(
      EnvironmentFailure(
        detail="status \{status} after \{attempt + 1} attempts on endpoint \{endpoint.value}",
      ),
    )
  }
  let j = if jitter < 0.0 { 0.0 } else if jitter > 1.0 { 1.0 } else { jitter }
  let cap = params.cap.ms.to_double()
  let mut ceiling = params.base.ms.to_double()
  let mut i = 0
  while i < attempt && ceiling < cap {
    ceiling = ceiling * 2.0
    i += 1
  }
  if ceiling > cap {
    ceiling = cap
  }
  let mut ms = (j * ceiling).to_int64()
  match retry_after {
    Some(floor) => if floor.ms > ms { ms = floor.ms }
    None => ()
  }
  RetryAfter({ ms, })
}
