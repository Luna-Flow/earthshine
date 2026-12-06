///|
test "import request codecs preserve text and optional worktree placement" {
  for worktree_of in [None, Some("source-session")] {
    let payload : @protocol.SessionImportPayload = {
      text: "{}",
      workspace: "/project",
      worktree_of,
    }
    let encoded = payload.to_json()
    let decoded : @protocol.SessionImportPayload = @json.from_json(encoded)
    assert_eq(decoded, payload)
    assert_true(
      match worktree_of {
        None => encoded is { "worktree_of": Null, .. }
        Some(_) => encoded is { "worktree_of": String("source-session"), .. }
      },
    )
  }
  let invalid : Array[Json] = [
    { "workspace": "/project" },
    { "text": null, "workspace": "/project" },
    { "text": "{}", "workspace": "/project", "worktree_of": [] },
  ]
  for json in invalid {
    let refused = try {
      let _ : @protocol.SessionImportPayload = @json.from_json(json)
      false
    } catch {
      _ => true
    }
    assert_true(refused)
  }
}

///|
test "import reply carries the session id and preserves failure diagnostics" {
  let success : Json = { "status": "success", "session_id": "desktop-imported" }
  let reply : @protocol.SessionImportReply = @json.from_json(success)
  assert_true(reply is Success("desktop-imported"))
  assert_eq(reply.to_json(), success)
  let failure : Json = {
    "status": "failed",
    "message": "Expected an Earthshine conversation export JSON file.",
  }
  let reply : @protocol.SessionImportReply = @json.from_json(failure)
  assert_true(
    reply is Failed("Expected an Earthshine conversation export JSON file."),
  )
  assert_eq(reply.to_json(), failure)
}
