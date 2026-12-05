# Background job lifecycle

Included in `just test` and native CI. Run it separately with
`just test-turn-finish`, or directly against the native CLI:

```sh
moon build . --target native
moon run tests/integration/turn_finish.mbtx \
  _build/native/debug/build/moonbitlang/openseek/openseek.exe
```

The local scripted provider checks the actual request messages through a real
`mbtx` background execution, plain-text finish reminder, `job_wait`, completion
notice, `job_output`, and explicit `finish`. A file gate controls completion.
The test does not call an external model service. It uses MoonBit's async HTTP
and subprocess APIs and the same runtime dependencies as `mbtx`.

The agent and runtime MoonBit tests cover input, cancellation, invalid calls,
multi-job selection, and notification ordering separately.

A second real `serve` scenario clears the goal through stdin while `job_wait`
observes a gated job. The next model request must report `user_input` before the
job is released, proving that the command dispatcher wakes the active turn.

`just test-turn-finish` also runs the durable-session scenarios
`messages.mbtx`, `requests.mbtx`, `suspend.mbtx` and `scheduled_turns.mbtx`.
The last starts `serve` with `--scheduled-turns` on a one-second clock
(`EARTHSHINE_SCHEDULED_TURN_CLOCK_MS`, for tests only): after the person's
first turn the engine starts the offer turn by itself, the session answers
with `set_schedule`, and the next scheduled turn names the message it never
read as waiting. The person's prompt cuts that turn short and runs next. The
script checks that no run event of a scheduled turn reaches stdout and that
`luna.jsonl` records each offer, answer, start and end.

# Subagents

`just test-subagents` runs `tests/integration/subagents.mbtx` against the native
CLI: a `run` with a durable session starts two explore subagents with the
`subagent` tool, waits, reads both reports with `job_output`, and finishes. One
local scripted server answers the parent and the two real child processes,
which reach it through the forwarded `--api-url`; a child is recognized by its
`submit_answer` tool and routed by a marker in its query. Afterwards each
child's session holds its transcript and `report.json`, and no claim file is
left. No model credentials or network are needed.

`tests/integration/subagent_send.mbtx` (also under `just test-subagents`)
redirects a running explore subagent with `subagent_send`: the child's first
step is held until the instruction is posted, and its next model request must
carry it.

`tests/integration/approval_review.mbtx` (also under `just test-subagents`)
runs `run --approval review`: the model asks `remove` to delete a file the
agent did not create, and a real `--kind approval` child answers the
permission question. The child's `allow` deletes the file and its `deny`
keeps it; either way it saw the user's message and its transcript records the
verdict.

`tests/integration/model_slots.mbtx` (also under `just test-subagents`) is
milestone S3's check. A local proxy serves four requests at once and refuses
the rest with HTTP 429 "Too many concurrent proxy requests"; the parent starts
16 explore subagents in one batch against it, with its model slots in a fresh
`EARTHSHINE_SLOTS_DIR` and a limiter that starts at six. Every child must
report, and the run must succeed; the ledger must show each slot and
admission place taken within the room the limit allowed at that moment; some
children must have been shown to the parent as queued; the 429s must have
lowered the limit; and `earthshine slots --format json` must find nothing
held or waiting and no remainder in the ledger.

# File artifact scripts

The bundled artifact scripts and example projects run through the real mbtx tool
in an isolated scratch directory:

```sh
moon test tests/integration/artifact_generation/scripts --target native
moon test tests/integration/artifact_generation/scripts --target wasm
```

Native and Wasm CI include this suite.

# Interactive answers

The offline test
`moon test tests/integration/artifact_generation/offline --target native` drives a
scripted model through the actual mbtx tool, script and component compilation,
repair, packaging and a selected-state follow-up. It runs with the standard native
MoonBit test suite.

Live acceptance is explicit and separate from offline CI:

```sh
moon run tests/integration/artifact_generation --target native -- ENGINE_SETTINGS_FILE
```

The client reads the configured DeepSeek key and creates an isolated temporary
workspace and scratch. The model authors, checks, tests and packages a small
Rabbita explanation.
It saves the generated page, source revision, answer and session trace in the
printed acceptance directory.
An unfinished acceptance can continue by passing that directory as a second
argument. This command is not part of `just test` and needs explicit live
service configuration.

# Built-in guide acceptance

For the TUI release path, start a native TUI outside
the checkout **without `--engine`**, with the release Wasm engine preloaded in
an isolated `moonx` cache, no `share/`, and no session or script build cache.
Use a loopback scripted provider; deny external network and checkout access to
the TUI and its children. Compare the zero-argument listing with the IDs and
descriptions from the guide files. Compare each single-ID tool message in the
next provider request with the guide body, rather than the terminal preview.

# Bundled workflows

`just test-workflows` runs the native MoonBit fixture package at
`tests/integration/workflows`. It compiles the actual bundled scripts as Wasm
and runs them against a fake host: a local HTTP server that speaks the PTC
protocol (`OPENSEEK_PTC`) and answers `subagent`, `job_wait`, `job_output` and
`audit_context` from a script, serving reports in small chunks. The runner
also doubles as the fake `gh` executable; no Python, shell scripts, network
access, or model credentials are needed. Builds and fixture files live in a
temporary directory, keeping the bundled resource tree clean.

The subagent workflow tests cover success, partial failure, a missing host, a
full session, empty answers, bounded context, nested-package discovery, and citation
validation (including escaping symlinks and invalid line numbers); the review
script's criteria resolution (arguments, the engine's standing goal, or both),
baseline forwarding and override, the failing exit on blockers, and usage
errors. The CI tests
cover stable completion, PR-head replacement, failure/cancellation states,
registration gaps, errors, timeouts, and diagnostic argument lists.

Run the same suite directly with:

```sh
moon run tests/integration/workflows
```

The native CI job runs that command too, since its target matrix does not invoke
`just test`. These subprocess/symlink fixtures run on Linux and macOS. The
pre-existing background lifecycle suite above is separate.
