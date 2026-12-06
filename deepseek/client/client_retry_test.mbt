///|
/// A server whose first `failures` responses are `status`, after which it
/// serves a minimal valid chat completion (or an SSE stream when `sse`).
/// Returns the endpoint URL and a counter of requests actually received.
async fn flaky_server(
  group : @async.TaskGroup[Unit],
  failures~ : Int32,
  status~ : Int32,
  sse~ : Bool = false,
) -> (String, Ref[Int32])? {
  guard bind_test_server("local TCP bind unavailable; skipping retry test")
    is Some(server) else {
    return None
  }
  let hits : Ref[Int32] = { val: 0, }
  group.spawn_bg(no_wait=true) <| () => {
    server.run_forever(
      (_request, body, conn) => {
        let _ = body.read_all()
        hits.val += 1
        if hits.val <= failures {
          conn.send_response(status, "Error", extra_headers={
            "Content-Type": "text/plain",
          })
          conn.write("synthetic failure")
        } else if sse {
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": "text/event-stream",
          })
          conn.write(
            "data: {\"choices\":[{\"delta\":{\"content\":\"ok\"}}]}\n\n",
          )
          conn.write("data: [DONE]\n\n")
        } else {
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": "application/json",
          })
          conn.write(
            "{\"choices\":[{\"message\":{\"role\":\"assistant\",\"content\":\"ok\"}}]}",
          )
        }
      },
      max_connections=8,
    )
  }
  Some(("http://127.0.0.1:\{server.addr.port()}/chat/completions", hits))
}

///|
/// The retrying client these tests drive: the fake key, the flaky server's
/// endpoint, and a 1ms backoff so a retry budget is exercised without real
/// sleeps. Only the attempt budget varies per test.
fn retry_client(url : String, attempts~ : Int32) -> @client.Client {
  Client(
    api_key="test-key",
    api_url=url,
    retry_attempts=attempts,
    retry_backoff_ms=1,
  )
}

///|
async test "chat retries transient 5xx and succeeds" {
  @async.with_task_group() <| group => {
    guard flaky_server(group, failures=2, status=503) is Some((url, hits)) else {
      return
    }
    let client = retry_client(url, attempts=3)
    let response = client.chat([ChatMessage(User, content=[Text("hello")])])
    assert_eq(response.content, "ok")
    assert_eq(hits.val, 3)
  }
}

///|
async test "chat gives up after the retry budget with the API error" {
  @async.with_task_group() <| group => {
    guard flaky_server(group, failures=99, status=500) is Some((url, hits)) else {
      return
    }
    let client = retry_client(url, attempts=2)
    let _ = client.chat([ChatMessage(User, content=[Text("hello")])]) catch {
      error => {
        assert_true("\{error}".contains("DeepSeek API error 500"))
        assert_eq(hits.val, 2)
        return
      }
    }
    fail("expected exhausted retries")
  }
}

///|
async test "chat never retries a non-429 client error" {
  @async.with_task_group() <| group => {
    guard flaky_server(group, failures=99, status=400) is Some((url, hits)) else {
      return
    }
    let client = retry_client(url, attempts=3)
    let _ = client.chat([ChatMessage(User, content=[Text("hello")])]) catch {
      error => {
        assert_true("\{error}".contains("DeepSeek API error 400"))
        assert_eq(hits.val, 1)
        return
      }
    }
    fail("expected immediate failure")
  }
}

///|
async test "streaming chat retries a pre-stream 429 and then streams" {
  @async.with_task_group() <| group => {
    guard flaky_server(group, failures=1, status=429, sse=true)
      is Some((url, hits)) else {
      return
    }
    let client = retry_client(url, attempts=3)
    let deltas : Array[String] = []
    let response = client.chat(
      [ChatMessage(User, content=[Text("hello")])],
      stream=StreamHandler(on_content_delta=delta => deltas.push(delta)),
    )
    assert_eq(response.content, "ok")
    assert_eq(deltas.join("|"), "ok")
    assert_eq(hits.val, 2)
  }
}

///|
async test "streaming Kimi chat retries a pre-stream 502 and then streams" {
  @async.with_task_group() <| group => {
    guard flaky_server(group, failures=1, status=502, sse=true)
      is Some((url, hits)) else {
      return
    }
    let client = @client.Client(
      api_key="test-key",
      model=Kimi(K27Code),
      api_url=url,
      retry_attempts=3,
      retry_backoff_ms=1,
    )
    let deltas : Array[String] = []
    let response = client.chat(
      [ChatMessage(User, content=[Text("hello")])],
      stream=StreamHandler(on_content_delta=delta => deltas.push(delta)),
    )
    assert_eq(response.content, "ok")
    assert_eq(deltas.join("|"), "ok")
    assert_eq(hits.val, 2)
  }
}

///|
/// A 2xx connection that dies before any event is transport-shaped: with no
/// delta delivered, the stream call retries and the second connection
/// serves the full stream.
async test "streaming chat retries a pre-delta stream drop" {
  @async.with_task_group() <| group => {
    guard bind_test_server("local TCP bind unavailable; skipping retry test")
      is Some(server) else {
      return
    }
    let hits : Ref[Int32] = { val: 0, }
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever(
        (_request, body, conn) => {
          let _ = body.read_all()
          hits.val += 1
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": "text/event-stream",
          })
          if hits.val > 1 {
            conn.write(
              "data: {\"choices\":[{\"delta\":{\"content\":\"ok\"}}]}\n\n",
            )
            conn.write("data: [DONE]\n\n")
          }
        },
        max_connections=8,
      )
    }
    let url = "http://127.0.0.1:\{server.addr.port()}/chat/completions"
    let client = retry_client(url, attempts=3)
    let response = client.chat(
      [ChatMessage(User, content=[Text("hello")])],
      stream=StreamHandler(on_content_delta=_ => ()),
    )
    assert_eq(response.content, "ok")
    assert_eq(hits.val, 2)
  }
}

///|
/// Once a delta has been delivered, a failure must surface instead of
/// retrying — replaying the stream would hand the consumer duplicate
/// content. The server streams one delta then ends without [DONE] on every
/// request, so a retry (if one wrongly happened) would be observable as a
/// second hit.
async test "streaming chat never retries after the first delta" {
  @async.with_task_group() <| group => {
    guard bind_test_server("local TCP bind unavailable; skipping retry test")
      is Some(server) else {
      return
    }
    let hits : Ref[Int32] = { val: 0, }
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever(
        (_request, body, conn) => {
          let _ = body.read_all()
          hits.val += 1
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": "text/event-stream",
          })
          conn.write(
            "data: {\"choices\":[{\"delta\":{\"content\":\"partial\"}}]}\n\n",
          )
        },
        max_connections=8,
      )
    }
    let url = "http://127.0.0.1:\{server.addr.port()}/chat/completions"
    let client = retry_client(url, attempts=3)
    let deltas : Array[String] = []
    let _ = client.chat(
      [ChatMessage(User, content=[Text("hello")])],
      stream=StreamHandler(on_content_delta=delta => deltas.push(delta)),
    ) catch {
      error => {
        assert_true("\{error}".contains("ended before [DONE]"))
        assert_eq(deltas.join("|"), "partial")
        assert_eq(hits.val, 1)
        return
      }
    }
    fail("expected truncated stream error")
  }
}

///|
/// A consumer that supplies `on_retry` promises to discard every delta from
/// the failed attempt. That makes a transport/EOF interruption replayable: the
/// callback clears "partial" before the second request delivers "replacement".
async test "streaming chat retries after a delta when the consumer opts in" {
  @async.with_task_group() <| group => {
    guard bind_test_server("local TCP bind unavailable; skipping retry test")
      is Some(server) else {
      return
    }
    let hits : Ref[Int32] = { val: 0, }
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever(
        (_request, body, conn) => {
          let _ = body.read_all()
          hits.val += 1
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": "text/event-stream",
          })
          if hits.val == 1 {
            conn.write(
              "data: {\"choices\":[{\"delta\":{\"content\":\"partial\"}}]}\n\n",
            )
          } else {
            conn.write(
              "data: {\"choices\":[{\"delta\":{\"content\":\"replacement\"}}]}\n\n",
            )
            conn.write("data: [DONE]\n\n")
          }
        },
        max_connections=8,
      )
    }
    let url = "http://127.0.0.1:\{server.addr.port()}/chat/completions"
    let client = @client.Client(
      api_key="test-key",
      api_url=url,
      retry_attempts=3,
      retry_backoff_ms=1,
    )
    let deltas : Array[String] = []
    let retries : Array[String] = []
    let response = client.chat(
      [ChatMessage(User, content=[Text("hello")])],
      stream=StreamHandler(on_content_delta=delta => deltas.push(delta), on_retry=(
        attempt,
        max_attempts,
        reason,
      ) => {
        deltas.clear()
        retries.push("\{attempt}/\{max_attempts}: \{reason}")
      }),
    )
    assert_eq(response.content, "replacement")
    assert_eq(deltas.join("|"), "replacement")
    assert_eq(hits.val, 2)
    assert_eq(retries, ["2/3: Stream ended before [DONE]"])
  }
}

///|
/// Tool-call deltas carry no text, so the content callbacks never fire —
/// but they are model output all the same. A stream that emits only a
/// tool-call delta and then drops must surface the failure rather than
/// retry: a replay could generate (and bill) a different call. (Codex
/// review: the bail flag used to track callback-delivered text only.)
async test "streaming chat never retries after a tool-call-only delta" {
  @async.with_task_group() <| group => {
    guard bind_test_server("local TCP bind unavailable; skipping retry test")
      is Some(server) else {
      return
    }
    let hits : Ref[Int32] = { val: 0, }
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever(
        (_request, body, conn) => {
          let _ = body.read_all()
          hits.val += 1
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": "text/event-stream",
          })
          conn.write(
            "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"call_1\",\"function\":{\"name\":\"read\",\"arguments\":\"{}\"}}]}}]}\n\n",
          )
        },
        max_connections=8,
      )
    }
    let url = "http://127.0.0.1:\{server.addr.port()}/chat/completions"
    let client = retry_client(url, attempts=3)
    let _ = client.chat(
      [ChatMessage(User, content=[Text("hello")])],
      stream=StreamHandler(on_content_delta=_ => ()),
    ) catch {
      error => {
        assert_true("\{error}".contains("ended before [DONE]"))
        assert_eq(hits.val, 1)
        return
      }
    }
    fail("expected truncated stream error")
  }
}

///|
/// A URL the HTTP client cannot even parse is a caller error, not a transient
/// one: every `URIParseError` fails the first attempt without a retry.
async test "chat does not retry an unparseable endpoint URL" {
  let retries = Ref(0)
  let client = retry_client("ftp://127.0.0.1/chat/completions", attempts=3)
  let message = try {
    ignore(
      client.chat(
        [ChatMessage(User, content=[Text("hello")])],
        stream=StreamHandler(on_content_delta=_ => (), on_retry=(_, _, _) => {
          retries.val += 1
        }),
      ),
    )
    "succeeded"
  } catch {
    error => "\{error}"
  }
  assert_eq(retries.val, 0)
  assert_true(message.contains("cannot be retried automatically"))
}

///|
/// A client told it may wait out a rate or concurrency limit starts fresh
/// retry budgets after a pause instead of failing at the end of the first.
async test "chat waits out HTTP 429 past its retry budget when allowed" {
  @async.with_task_group() <| group => {
    guard flaky_server(group, failures=5, status=429) is Some((url, hits)) else {
      return
    }
    let client = @client.Client(
      api_key="test-key",
      api_url=url,
      retry_attempts=2,
      retry_backoff_ms=1,
      rate_limit_wait_ms=60_000,
    )
    let response = client.chat([ChatMessage(User, content=[Text("hello")])])
    assert_eq(response.content, "ok")
    assert_eq(hits.val, 6)
  }
}

///|
/// Patience covers only 429: other failures end with the budget, as before,
/// and a client with no patience gives up on 429 at its budget too.
async test "chat waits out only 429, and only when allowed" {
  @async.with_task_group() <| group => {
    guard flaky_server(group, failures=99, status=503) is Some((url, hits)) else {
      return
    }
    let client = @client.Client(
      api_key="test-key",
      api_url=url,
      retry_attempts=2,
      retry_backoff_ms=1,
      rate_limit_wait_ms=60_000,
    )
    let failed = try {
      ignore(client.chat([ChatMessage(User, content=[Text("hello")])]))
      false
    } catch {
      _ => true
    }
    assert_true(failed)
    assert_eq(hits.val, 2)
  }
  @async.with_task_group() <| group => {
    guard flaky_server(group, failures=99, status=429) is Some((url, hits)) else {
      return
    }
    let client = retry_client(url, attempts=2)
    let failed = try {
      ignore(client.chat([ChatMessage(User, content=[Text("hello")])]))
      false
    } catch {
      _ => true
    }
    assert_true(failed)
    assert_eq(hits.val, 2)
  }
}

///|
/// Once the wait has run out, the budget then running is the last.
async test "chat gives up on 429 once its wait has run out" {
  @async.with_task_group() <| group => {
    guard flaky_server(group, failures=99, status=429) is Some((url, hits)) else {
      return
    }
    let client = @client.Client(
      api_key="test-key",
      api_url=url,
      retry_attempts=2,
      retry_backoff_ms=1,
      rate_limit_wait_ms=1,
    )
    let failed = try {
      ignore(client.chat([ChatMessage(User, content=[Text("hello")])]))
      false
    } catch {
      _ => true
    }
    assert_true(failed)
    // One budget, then one more started inside the wait, then no more.
    assert_true(hits.val >= 2 && hits.val <= 4, msg="\{hits.val}")
  }
}

///|
/// With request slots installed, each attempt holds a slot on the client's
/// endpoint while it is in flight and gives it back with how it ended: the
/// 429s as `TooMany`, the answer as `Succeeded`. Waiting for a slot is not
/// an attempt. The slots are process-wide and other tests may run requests
/// at the same time, so only this test's endpoint is recorded.
async test "each attempt holds a slot and reports how it ended" {
  let log : Array[(String, String)] = []
  @client.install_request_slots(
    Some({
      acquire: (url, on_wait) => {
        on_wait({ endpoint: url, limit: 1, in_use: 1, ahead: 0, })
        log.push((url, "acquire"))
        {
          release: outcome => {
            log.push(
              (
                url,
                match outcome {
                  Succeeded => "Succeeded"
                  TooMany => "TooMany"
                  Failed => "Failed"
                  Abandoned => "Abandoned"
                },
              ),
            )
          },
        }
      },
    }),
  )
  defer @client.install_request_slots(None)
  @async.with_task_group() <| group => {
    guard flaky_server(group, failures=2, status=429, sse=true)
      is Some((url, hits)) else {
      return
    }
    let client = retry_client(url, attempts=3)
    let waits : Array[@client.SlotWait] = []
    let response = client.chat(
      [ChatMessage(User, content=[Text("hello")])],
      stream=StreamHandler(on_content_delta=_ => (), on_slot_wait=w => {
        waits.push(w)
      }),
    )
    assert_eq(response.content, "ok")
    assert_eq(hits.val, 3)
    let mine = log.filter(entry => entry.0 == url).map(entry => entry.1)
    assert_eq(mine, [
      "acquire", "TooMany", "acquire", "TooMany", "acquire", "Succeeded",
    ])
    assert_eq(waits.length(), 3)
    assert_eq(waits[0].endpoint, url)
  }
}
