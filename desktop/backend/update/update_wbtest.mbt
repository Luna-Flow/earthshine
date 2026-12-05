///|
fn expect_manifest_error(manifest : Json, reason~ : String) -> Unit raise {
  try newer_update(manifest, current="0.1.0", platform_key=None) catch {
    MalformedManifest(reason=actual) => assert_eq(actual, reason)
    _ => fail("unexpected manifest-error constructor")
  } noraise {
    _ => fail("expected a malformed-manifest raise")
  }
}

///|
test "a served manifest that cannot be decoded raises" {
  expect_manifest_error("nonsense", reason="the manifest carries no version")
  expect_manifest_error(
    { "version": 2 },
    reason="the manifest carries no version",
  )
  expect_manifest_error(
    { "version": "latest" },
    reason="the manifest version is not semver: latest",
  )
}

///|
fn expect_malformed(manifest : Json, reason~ : String) -> Unit raise {
  try
    newer_update(manifest, current="0.1.0", platform_key=Some("macos-arm64"))
  catch {
    MalformedArtifact(version~, reason=actual) => {
      assert_eq(version, "0.2.0")
      assert_eq(actual, reason)
    }
    _ => fail("unexpected manifest-error constructor")
  } noraise {
    _ => fail("expected a malformed-artifact raise")
  }
}

///|
test "a malformed platforms entry raises with what is wrong" {
  expect_malformed(
    {
      "version": "0.2.0",
      "url": "https://example.com/releases",
      "platforms": {
        "macos-arm64": { "url": "https://example.com/a.zip", "sha256": "short" },
      },
    },
    reason="the package sha256 is not a hex digest",
  )
  // A schemeless or non-https url — a misconfigured releases base url on
  // the server — must surface, not read as "no package".
  expect_malformed(
    {
      "version": "0.2.0",
      "url": "https://example.com/releases",
      "platforms": {
        "macos-arm64": { "url": "example.com/a.zip", "sha256": TestSha },
      },
    },
    reason="the package url is not https: example.com/a.zip",
  )
  expect_malformed(
    {
      "version": "0.2.0",
      "platforms": { "macos-arm64": { "note": "coming soon" } },
    },
    reason="the platform entry lacks url/sha256",
  )
}

///|
/// Serve the channel layout GitHub uses: the tag URL redirects to the asset
/// host, which answers with the manifest; `/missing` is a channel that has
/// published nothing yet, `/down` a server failure.
async fn with_channel_server(test_ : async (String) -> Unit) -> Unit {
  @async.with_timeout(5000) <| () => {
    @async.with_task_group() <| group => {
      let server = @http.Server(@socket.Addr::parse("127.0.0.1:0")) catch {
        error if "\{error}".contains("Operation not permitted") => {
          println("local TCP bind unavailable; skipping test: \{error}")
          return
        }
        error => raise error
      }
      defer server.close()
      group.spawn_bg(no_wait=true) <| () => {
        server.run_forever(
          (request, conn) => {
            let _ = conn.read_all()
            match request.path {
              "/download/update-channel/latest.json" => {
                conn.send_response(302, "Found", extra_headers={
                  "Location": "/asset/latest.json",
                  "Content-Length": "0",
                })
                conn.end_response()
              }
              "/asset/latest.json" => {
                let body =
                  #|{"version":"0.2.0","url":"https://example.com/releases/tag/v0.2.0"}
                conn.send_response(200, "OK", extra_headers={
                  "Content-Length": "\{body.length()}",
                })
                conn.text.write(body)
                conn.end_response()
              }
              "/missing/latest.json" => {
                conn.send_response(404, "Not Found", extra_headers={
                  "Content-Length": "9",
                })
                conn.text.write("Not Found")
                conn.end_response()
              }
              _ => {
                conn.send_response(500, "Internal Server Error", extra_headers={
                  "Content-Length": "0",
                })
                conn.end_response()
              }
            }
          },
          max_connections=1,
        )
      }
      test_("http://127.0.0.1:\{server.local_addr().port}")
    }
  }
}

///|
async test "the channel manifest is read through the asset redirect" {
  with_channel_server(base => {
    let info = fetch_update(
      "\{base}/download/update-channel/latest.json",
      current="0.1.0",
    )
    guard info is Some(info) else { fail("expected a newer release") }
    assert_eq(info.version, "0.2.0")
    assert_eq(
      info.download_url,
      Some("https://example.com/releases/tag/v0.2.0"),
    )
    assert_true(
      fetch_update(
        "\{base}/download/update-channel/latest.json",
        current="0.2.0",
      )
      is None,
    )
  })
}

///|
async test "a channel with nothing published reads as no update" {
  with_channel_server(base => {
    assert_true(
      fetch_update("\{base}/missing/latest.json", current="0.1.0") is None,
    )
  })
}

///|
async test "a server failure stays unreachable" {
  with_channel_server(base => {
    try fetch_update("\{base}/down/latest.json", current="0.1.0") catch {
      Unreachable(reason~) =>
        assert_eq(reason, "the update server answered HTTP 500")
      error => raise error
    } noraise {
      _ => fail("expected the check to be unreachable")
    }
  })
}
