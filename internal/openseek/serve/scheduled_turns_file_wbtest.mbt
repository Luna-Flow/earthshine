///|
test "the host file gives a session its own plan only while the host allows them" {
  let file : Json = {
    "allowed": true,
    "daily_total": 12,
    "ledger": "/rt/scheduled-turns.ledger",
    "sessions": { "s1": { "every_minutes": 90, "daily_cap": 2 } },
  }
  guard scheduled_turns_grant(file, "s1", clock_ms=None) is Some(grant) else {
    fail("a session with a plan is given scheduled turns")
  }
  assert_eq(grant.limits.min_every.ms, 90L * 60_000L)
  assert_eq(grant.limits.default_every.ms, 90L * 60_000L)
  assert_eq(grant.limits.daily_cap, 2)
  assert_eq(grant.daily_total, 12)
  assert_eq(grant.ledger, Some("/rt/scheduled-turns.ledger"))
  // Another session has no plan; a host that does not allow them gives none.
  assert_true(scheduled_turns_grant(file, "s2", clock_ms=None) is None)
  let disallowed : Json = {
    "allowed": false,
    "daily_total": 12,
    "sessions": { "s1": { "every_minutes": 90, "daily_cap": 2 } },
  }
  assert_true(scheduled_turns_grant(disallowed, "s1", clock_ms=None) is None)
  // The test clock shortens the plan's spacing.
  guard scheduled_turns_grant(file, "s1", clock_ms=Some(500)) is Some(fast) else {
    fail("the test clock keeps the grant")
  }
  assert_eq(fast.limits.min_every.ms, 500L)
}

///|
test "the host's daily total counts every start of the last day" {
  let day = 86_400_000L
  let now = 10L * day
  assert_true(ledger_allows([], 2, now))
  assert_true(ledger_allows([now - day - 1L, now - 10L], 2, now))
  assert_false(ledger_allows([now - day + 1L, now - 10L], 2, now))
}

///|
async test "the ledger records starts and prunes the old ones once long" {
  let dir = @fs.tmpdir(prefix="earthshine-ledger-")
  defer @fs.rmdir(dir, recursive=true)
  let path = "\{dir}/scheduled-turns.ledger"
  let now = 10L * 86_400_000L
  ledger_record(path, ledger_starts(path), now)
  ledger_record(path, ledger_starts(path), now + 1L)
  assert_eq(ledger_starts(path), [now, now + 1L])
  let long : Array[Int64] = Array::makei(LedgerPruneLines, i => i.to_int64())
  ledger_record(path, long, now + 2L)
  assert_eq(ledger_starts(path), [now + 2L])
}
