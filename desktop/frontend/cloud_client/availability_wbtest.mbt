///|
async test "without Cloud no Cloud request leaves the page" {
  // The guard raises before any connection: nothing listens on this port.
  let failure = try
    request("http://127.0.0.1:9", "/v1/sessions", Get, token="ts_fixture")
  catch {
    RequestError(failure) => Some(failure)
    _ => None
  } noraise {
    _ => None
  }
  assert_true(failure is Some(ServiceNotConfigured))
}
