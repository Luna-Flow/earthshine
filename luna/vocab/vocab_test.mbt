///|
test "suspend reasons attribute to the environment unless a person acted" {
  let e : @vocab.SuspendReason = InsufficientResources
  assert_true(e.attribution() is Environment)
  assert_true(e.resumes_by_itself())
  let p : @vocab.SuspendReason = ManualSuspend(by={ value: "p", }, reason=None)
  assert_true(p.attribution() is Person)
  assert_true(!p.resumes_by_itself())
  assert_true(
    !@vocab.SuspendReason::StepLimitReached(used=3).resumes_by_itself(),
  )
}

///|
test "priority order" {
  let hi : @vocab.Priority = { rank: 1, }
  assert_true(hi.before(@vocab.Priority::default()))
  let t0 : @vocab.Instant = { ms: 10L, }
  assert_eq(t0.until(t0.after({ ms: 5L, })).ms, 5L)
}

///|
test "suspend reasons round-trip through JSON with plain ids" {
  let reasons : Array[@vocab.SuspendReason] = [
    ProviderError(detail="rate limited (429) after retries"),
    InsufficientBalance(endpoint={ value: "api.x.io", }),
    ModelUnavailable({ endpoint: { value: "api.x.io", }, name: "m1", }),
    InsufficientResources,
    StepLimitReached(used=12),
    ManualSuspend(by={ value: "ann", }, reason=Some("rest")),
    ManualSuspend(by={ value: "ann", }, reason=None),
  ]
  for reason in reasons {
    let back : @vocab.SuspendReason = @json.from_json(ToJson::to_json(reason))
    assert_eq(back, reason)
  }
  json_inspect(reasons[2], content=[
    "ModelUnavailable",
    { "endpoint": "api.x.io", "model": "m1" },
  ])
}
