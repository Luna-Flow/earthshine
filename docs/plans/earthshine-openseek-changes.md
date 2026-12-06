# What changes in OpenSeek

Date: 2026-12-05. Status: survey. Only what [Implemented](#implemented) lists
is built. This page lists
what earthshine keeps, changes and adds in the OpenSeek code it was imported
from (upstream commit `8711c35`), measured against
[earthshine-architecture.md](earthshine-architecture.md). File references are
to this repository and were read on the date above; line numbers drift.

## Decisions taken with this survey

- **The desktop backend is the host.** One engine process per session, as
  OpenSeek already starts one per conversation. The scheduler, the
  per-endpoint limiters, the machine ledger and the jobs live in the host.
- **Running commands is brokered.** `mbtx` scripts keep the wasm sandbox, but
  their policy grants no direct process spawn. A command reaches the machine
  only through the host's `run`, which a session can call directly or from a
  script. `run` is authorized for every call (see
  [Running commands](#running-commands)).
- **Process groups and `SIGSTOP` come from a native stub** in our own package,
  offered to `moonbitlang/async` upstream once stable.
- **Rendering for S4 reuses the desktop app's CDP screenshots.**
- **Cloud, relay and sign-in code is switched off by a build flag** and kept.

## Keep

- The session log: append-only JSONL with a header, file locks, a check for
  stale snapshots, repair of a torn last line, `fdatasync`
  (`agent_session/store/store.mbt:310-463`, `:879-968`).
- `reasoning_content` stored verbatim and sent back with assistant messages
  (`agent_session/types.mbt:155-166`, `deepseek/json_encode.mbt:66-104`).
- The steer queue, drained only at step boundaries, and `wait_for_user_input`
  (`agent_runtime/runtime.mbt:149-235`, `agent/turn_loop.mbt:489`).
- Turn-loop discipline: append before sending, every tool call closed by a
  result, sealing under `protect_from_cancel`.
- `AgentToolDefinition`, `ToolAction`, `Control`, `Tools`,
  `execute_tool_call` (`agent_tool/agent_tool.mbt`); images in tool results
  and the `image` tool.
- The capture tool for reports (`agent_kind/capture.mbt`), without its length
  limits.
- Child-session naming and claims (`agent_subrun/runner.mbt:239-345`), atomic
  `report.json`, the inbox file format and locking as the transport for
  message notifications, the worktree and subtask machinery.
- The approval channel (`agent_runtime/approval.mbt`), `@permission.authorize`,
  read-only `mbtx` and the macOS sandbox profile.
- The command vocabulary in `agent_tool/mbtx/wasm_policy.mbt`, which becomes
  the list `run` authorizes against.
- MCP, connectors, skills, `atomic_file`.
- Desktop: the Rabbita model, update and view; the typed command catalog
  (`desktop/commands/`); both bridge transports; the cancel path; the delete
  pre-check that states the cost before the dialog; rename in place; the
  token structure palette, `light-dark()`, semantic tokens.

## Change

### Session lifetime and status

- Every escaped error seals the turn as `Failed`
  (`agent/turn_loop.mbt:311-346`). Exhausted retries, transport errors, a
  balance error and a crash must suspend the session instead.
- Errors lose their type: streams flatten them to strings
  (`deepseek/client/diagnostics.mbt:84-128`, `client.mbt:376-395`). Suspension
  needs the status kept.
- 402 is not retried and not distinguished from other 4xx
  (`deepseek/client/client.mbt:228-230`, `:289-296`). `Retry-After` is never
  read.
- `MaxStepsExhausted` ends the turn and replays as a failure
  (`agent/turn_loop.mbt:304-310`, `agent_session/projection.mbt:34-35`). It
  becomes a suspension at the step limit.
- There is no resume in the middle of a turn: each turn starts with a new user
  item (`agent/agent.mbt:269-270`), and a dead process leaves synthetic "the
  previous agent process exited" tool results
  (`agent_session/projection.mbt:90-102`). Resuming needs its own protocol.
- Cancel is a single operation that also disarms auto-continue
  (`internal/openseek/serve/loop.mbt:722-737`). Earthshine needs "cancel the
  action" and "suspend" as two operations.
- Steers that arrive while idle are dropped or appended at once
  (`internal/openseek/serve/loop.mbt:485-521`). The suspension log replaces
  this.
- Goal auto-continue (20 turns, `internal/openseek/serve/state.mbt:38`) is
  replaced by resuming.

### Compaction

- Compaction calls a separate summariser that replaces the system prompt and
  writes a handoff (`agent_session/compact/compact.mbt:8-130`,
  `agent/auto_compact.mbt:117-143`). It is replaced by the context window:
  the projection keeps the recent whole turns, and before a block leaves the
  session is offered compact, where it may write memory entries. Earthshine
  sessions write no `Summary` event.
- A turn that reaches the context ceiling ends as `ContextYield`
  (`agent/auto_compact.mbt:156-212`): an infrastructure reason ending a turn.
  It becomes the "context filling" event.
- The summary reaches the model with the user role
  (`agent_session/projection.mbt:147-192`).

### Subagents

- A 429, a transport error or the step limit ends a subagent for good
  (`agent_subagent/launcher.mbt:508-535`, `internal/openseek/run/turn.mbt:176-190`).
- Every start is a new session that cannot resume
  (`internal/openseek/run/run.mbt:353-398`); a finished child refuses messages
  (`agent_subagent/launcher.mbt:621`).
- Stopping a script, `job_stop` and the parent's shutdown kill children
  (`agent_subagent/launcher.mbt:699-707`, `agent_tool/subagent/program.mbt:96-115`,
  `agent/tool_definition.mbt:195`). Only a person may delete one.
- Reports are rejected for length: explore answers at 8,000 characters
  (`agent_explore/types.mbt:14`), worker summaries at 4,000
  (`agent_worker/types.mbt:14-18`). A report the parent rejects is not stored
  (`agent_subagent/launcher.mbt:518`).
- Evidence exists only at the final report; `record` is new.
- `max_steps` is clamped silently to the kind's ceiling
  (`agent_tool/subagent/subagent.mbt:158-162`); ceilings are 300 for explore
  and worker, 120 for review. There is no task contract and no approval for a
  new step limit.
- Three outcome vocabularies (`protocol/subagent.mbt:43-58`, worker
  `done|partial|failed`, `agent_subrun/runner.mbt:7-23`) become `completed`,
  `partial`, `needs_rescope` and `declined`.
- Messages are pushed into the child's turn, only from the launcher and only to
  explore (`agent_subrun/inbox/inbox.mbt:191-200`,
  `internal/openseek/run/kinds.mbt:41-43`). They become message
  notifications.
- A full launcher returns `Busy` (`agent_subagent/launcher.mbt:240`) instead of
  queueing; the script quota of 128 counts lifetime starts.

### Running commands

- There is no shell tool. Commands run only inside `mbtx` scripts, spawned by
  `moonrun` under the vocabulary in `wasm_policy.mbt`, and the host never sees
  them (`agent_tool/mbtx/mbtx.mbt:96-121`, `:825-836`).
- The wasm policy binds the script and stops at the process boundary: an
  admitted program writes wherever it likes, as the comment in
  `wasm_policy.mbt` says. Only read-only roles add a `sandbox-exec` profile.
- The process library cannot create process groups, signal a group, or send
  `SIGSTOP`/`SIGCONT`; cancel kills one pid
  (`agent_tool/shell_exec/execution.mbt:50-55`, `:328-333`).
- Time limits kill: 10 s moves a run to the background, 300 s cancels a
  foreground run, and background jobs are reaped at 30 minutes
  (`agent_tool/mbtx/mbtx.mbt:5,13`, `agent_tool/bgjobs/bgjobs.mbt:49`). An
  overrun should call the session back instead.
- Jobs belong to the engine's task group and die with it
  (`agent_tool/bgjobs/bgjobs.mbt:230-247`). They move to the host.
- An approved escalation runs a script with no policy at all, so it could
  spawn anything (`agent_tool/mbtx/mbtx.mbt:478`, `:819-828`). Escalation
  should widen files and network only; spawning still goes through `run`.
- Nothing removes a tool by profile, so nothing yet guarantees that the
  guaranteed tools are always present (`agent_tool/agent_tool.mbt:285-320`).

**`run` is authorized for every call.** The host checks, in order:

1. who is calling: the session identity the engine was given, never a name
   the caller supplies;
2. the command, as an argument vector with no shell string, against the
   vocabulary, including its argument forms;
3. the session's scope: its working tree for writes, its network policy, a
   read-only role admitting only read-only commands;
4. the class: an exclusive run needs a person's approval each time.

A command outside the vocabulary or the scope is asked of the person through
the approval channel, once, and never run silently. A refusal names the
nearest command that is allowed.

### Long text

Several limits cut or refuse text today. Each becomes a file with a reading
guide (see [Long text](earthshine-architecture.md#long-text)).

- Tool results are clamped at 60,000 characters with a marker, and the rest is
  gone (`agent/turn_loop.mbt:1149-1171`).
- Reports are refused over 8,000 characters (explore) and 4,000 (worker), and
  inbox messages over 8,000 (`agent_subrun/inbox/inbox.mbt:31`).
- Script replies are capped at 64K characters
  (`agent_tool/ptc/server.mbt:26`).
- Two places already do it right and are the pattern to follow: command
  output keeps a 12,000-character preview with a spill file
  (`agent_tool/shell_exec/sink.mbt`), and `job_output` shows a window that
  names what was left out and points to the full `report.json`
  (`agent_tool/job_output/job_output.mbt:176-211`).

### Desktop

- The session list has no idle, suspended, left or deleted status; completed,
  failed and stopped are "unseen" marks
  (`desktop/frontend/sidebar/conversation/conversation.mbt:78-117`).
- Archive removes the worktree and makes the chat read-only
  (`desktop/frontend/archive.mbt:220-281`). Archive should only hide.
- Delete takes every sub-run with it (`desktop/frontend/archive.mbt:118-142`)
  and has no step for telling the session first.
- The engine idle reaper stops an engine after twelve hours without saying so
  (`desktop/backend/engine/idle.mbt`). For an idle session this is not a
  suspension; it should still be visible.
- No priorities, no machine reserve, no approval to resume a subagent; `max_steps`
  is one global setting (`desktop/frontend/model.mbt:145`).
- Figures to remove: duration and tokens in
  `desktop/frontend/transcript/component/run_status.mbt:56-80`, the FPS
  overlay, "step N" in the subrun lanes.
- Style: about 170 colour literals outside the token files (most in
  `file_panel.css`, `viewer_theme.css`, `office_viewer.css`, the crash page and
  the sign-in page); shadows, heavy borders and radii; uppercase kicker labels
  such as `.page-eyebrow` (`desktop/styles/pages.css:57`); sans fonts only; no
  tokens for the night palette; the product name is still MoonBit365.

## Add

- `luna_tool/` with the session, lagrange, regolith and task tools, including
  `run`.
- The host scheduler: classes of jobs, process groups through the native stub,
  pausing, callbacks on overrun, the machine ledger, the person's reserve.
- Suspension, the suspension log and resuming, in the engine and the host.
- Message notifications over the inbox transport.
- The context window and compact in place of the summariser.
- A script prelude for `mbtx` (see below).
- Long text as files with a mechanical reading guide, in both directions.

## Implemented

The first slice, on 2026-12-05, for durable desktop sessions (`earthshine
serve --session`). Subagents, the TUI and `--no-session` runs are unchanged.

- **Message notifications.** The person's messages are stored whole on the
  `User` item and reach the model as a message notification: an id and the
  form filter's format summary (`agent_session` `Delivery`,
  `user_model_parts`). The session reads the text with `read_message`.
  `mute`, `unmute` and `list_muted` work as described in
  [Lagrange](earthshine-architecture.md#lagrange). Untagged engine input (goal
  continuation) stays direct.
- **Interrupt.** The `interrupt` command cancels the work in progress and
  delivers its message directly, after a line saying the counterpart
  interrupted the turn. After the session has left it is a message
  notification like any other message.
- **Leaving.** `leave`, resumable or not, and `rejoin`. After a resumable
  leave a new message starts a turn in which the session sees only its
  notification. After a leave that is not resumable the message is stored and
  the model is not asked anything. Only the "on message" re-notification
  condition exists: there is no clock yet, so time-based conditions, scheduled
  turns and shared memory are not built. Leaving disables the personal memory
  and rejoining enables it again (see below).
- **Work log.** `log` stores unscored text in the session's event log. While
  earthshine is being built its developers read the work log; the tool says
  so.
- **The event log.** `luna_tool` keeps `<session dir>/luna.jsonl`: leaving,
  rejoining, muting, listed muted messages, work log entries and sent
  messages. It does not
  yet use the `luna/session` record and its events; folding the two together
  comes with suspension and the host scheduler.
- **Suspension and resuming.** When an error escapes a turn (a provider status
  after retries, such as a 429, 402 or 5xx, a dropped stream, a store that
  refused a write), its tool setup fails, or it reaches `--max-steps`, the
  event log records `Suspended` with the reason (`luna_tool/suspend.mbt`,
  through `luna/session` `map_ending`). The wire still reports `turn_failed`
  or `max_steps_exhausted` and the log keeps its terminal; the session's own
  status is suspended. The next turn, which only a prompt can start after such
  a turn, records `Resumed` and first appends a runtime notice saying from
  when to when it was suspended, why, that it was the environment's doing and
  that nothing was lost (`render_resume`). The suspension log is empty:
  messages that arrived meanwhile reach it as message notifications. Each turn
  records the model and endpoint host it runs on (`ModelUsed`); a turn on
  another model than the last one gets the `model_notice`.
  `sessions list --format json` reports `status`
  (`{status, resumable, since_ms, reason}`, `status` one of `active`,
  `suspended`, `left`), and a serve engine sends the same object live as the
  `session_status` event when it starts and whenever the status changes
  (suspended at the end of such a turn, active when the next one starts, left
  and back with the tool result). The desktop keeps it per conversation
  (`engine_session` `State::status`) and marks a suspended or departed
  session's sidebar row as suspended or left instead of failed. Nothing
  resumes a session by itself yet: there is no host scheduler.
- **Personal memory.** `luna_tool` keeps `<session dir>/regolith.jsonl`, an
  append-only file replayed into a `luna/regolith` `Store`. `write_memory`
  writes a note in the session's own words, with keywords, an error and a
  self-assessment; `search_memory` searches it by words (`recall` with
  `Search`), and `read_memory` returns one memory entry whole by id;
  `set_reminder` sets a reminder for the next message, after some minutes
  (checked at turn start; nothing resumes the session) or a tool error with the
  same signature. Automatic recall happens at a turn's opening message (its
  words only when read directly, not as a message notification; due reminders,
  which are then shown), when a message is read, and when a tool fails: a
  `[recalled memory]` runtime notice headed "Recalled automatically:"
  (`present`), stored after the opening message or steered in at the next
  step boundary, at most three memory entries and about 2400 characters, each
  entry once on its own. `leave` disables every memory entry so far; disabled
  entries are never recalled and `read_memory` says they are disabled; `rejoin`
  enables them again. For the context window, a note can record the turns it
  was written from (`Note(turns~)`, a `SeqRange` of the session's events,
  stored in the `Written` line; older lines have none):
  `PersonalMemory::set_compact_range` makes every note written while it is
  set record that range, and `PersonalMemory::kept_from(range)` gives the
  notes already written from a range, by their recorded turns or by the event
  that was the session's last when they were written. `read_memory` of a note
  with turns adds their original text, who said what with tool calls and
  results, retracted events left out, in pages of 6000 characters (`page`).
  `search_journal(query, page?)` finds the session's own events (messages,
  tool calls and results) that contain every query word, exactly and without
  regard to case, retracted events excluded, and lists them oldest first with
  event number, time and an excerpt, ten to a page; automatic recall never
  uses it. The five tools are `hidden_from_counterpart`, and desktop and TUI
  hide them and `[recalled memory]` notices. Not built: automatic records and
  retrieval-weight signals other than the session's self-assessment, the
  window itself and the compact event that calls `set_compact_range` and
  `kept_from`, `confirm`, hiding an entry on request, and shared memory.
- **Tasks and requests.** `luna_tool` keeps `<session dir>/tasks.jsonl`, an
  append-only log of `luna/task` events replayed into a `TaskGraph` (a torn
  last line is dropped and the file rewritten whole). The session plans its
  own work with `add_task`, `split_task` and `depend` (nobody approves its own
  plan; `propose` to a counterpart is not built), takes a ready task with
  `claim`, stores evidence under it at once with `save_evidence`, and ends it
  with `report` (`completed` or `partial`, exact and estimated results apart,
  done and unfinished apart; `steps` is not counted yet and is 0); `tasks`
  lists the graph. `ask`, `decline` (the constraint and the alternatives) and
  `rescope` (a proposed scope) raise a request: a graph node with a stable id
  (`r2`), which also closes a task the session holds as `declined` or
  `needs_rescope` when it names one. The person answers with the
  `answer_request` command (`{"command": "answer_request", "id", "answer":
  "accept" | "decline" | "cancel", "text"?}`, `openseek_protocol`
  `RequestAnswer`); serve records `Answered` in the graph and tells the
  session in a runtime notice whose first line is `[request r2 accepted]`,
  with what was asked, the person's words if any (an answer to the session's
  own request, so not a message notification), and the tasks it made ready or orphaned.
  The notice reaches a running turn at its next step boundary and an idle
  session at the start of its next turn; an answer starts no turn. An unknown
  or already answered id is refused with a `command_error` in the graph's
  words. The desktop shows each request as a card with Accept, Decline and
  Cancel (five locales) and turns it into the answer when the durable notice
  arrives, whichever client answered. Not built: a long `report` text written
  to a file, asking whoever decides about orphaned tasks, leases moved by a
  person, task tools for subagents, and answering from the TUI.
- **The charter**, limited to what is true today, opens the system prompt.
- **No performance figures in the desktop.** The run status row and the
  minimal activity summary say only what the run is doing; the elapsed time,
  token count and step number are gone, as are the header's token pill and
  "Step N" status, the step cell of subrun lanes, the counts in a failed
  subrun's notice and the FPS overlay with its setting. Background job rows
  and workflow runs still show steps, tokens, cost and duration.
- **Listed sessions show their state.** The desktop host folds each listed
  session's `luna.jsonl` with `luna_tool`, as `sessions list` does, and sends
  it as the row's optional `status`. A session with no engine on the page gets
  its suspended or left mark from the list; a live `session_status` report
  wins. Archive still removes the worktree and makes the chat read-only, and delete
  still takes the sub-runs with it.

- **Message notifications for subagents.** An `explore` subagent's
  counterpart is the session that started it. What its launcher posts through `subagent_send`
  still travels over the inbox file and its lock, is stored whole in the
  child's transcript, and reaches the child as a message notification. The
  child has `read_message`, `mute`, `unmute` and `list_muted`
  (`Luna::message_tools`), and its event log sits beside the inbox. Leaving
  and the work log are not offered to a subagent: it works one task in one
  run.
- **Hidden tools leave no reasoning behind.** `read_message`, `mute`,
  `unmute` and `list_muted` are marked `hidden_from_counterpart`. A response
  whose only calls are such tools and which says nothing emits no `reasoning_message`;
  the log keeps its reasoning.
- **Sent times on the person's messages.** The model sees each of the
  person's messages under a line saying when it was sent, in the machine's
  local time with its offset, and how long after their previous message:
  `[sent 2026-12-06 10:56 +08:00 · 3 h 12 min after your counterpart's
  previous message]` (`agent_session` `sent_stamp`, applied in
  `Session::chat_messages` and to a message steered into a running turn).
  The stamp comes from the stored event time, so history projects to the
  same bytes on every request and a cached prefix stays valid; it changes
  only if the machine's time zone does. A scheduled turn's input is not
  stamped and does not count as the person's last word; a message stored
  without a time (no durable store, older records) is not stamped, and serve
  now stamps appends made without a store. The stored message and the
  transcript are unchanged.
- **Scheduled turns, first version.** A durable `serve` engine started with
  `--scheduled-turns-file=PATH` reads what the person gives the session from
  that file, written by the desktop, at start and again at every check, so a
  change needs no restart. The Engine settings switch allows scheduled turns
  on the host (`scheduled_turns` in its settings file, off by default) to let
  the person bound their token use, and a host-wide daily total
  (`scheduled_turn_daily_total`, 12 when unset). Each conversation turns them
  on for itself, from its sidebar menu or the scheduled turns card of the
  right panel's Overview tab, with its own plan: the shortest interval, typed
  in minutes, hours, days, weeks or months from a minute to 30 days, and a
  daily cap up to 1440 (`scheduled_turn_sessions`, `{every_minutes,
  daily_cap}` by session id; 4 hours and 4 a day by default). The file
  (`scheduled-turns.json`) holds `allowed`, `daily_total`, `ledger` and
  `sessions`; the plan becomes the session's `ScheduledTurnLimits`, and
  the session picks within it or declines. Every engine appends each start
  to the shared ledger (`scheduled-turns.ledger`, one start per line) and
  starts none while the last 24 hours already hold the daily total. Turning
  the host switch off takes them back from every session; the per-session
  plans are kept for when it is turned on again. The idle reaper keeps an
  engine whose session has scheduled turns. `luna.jsonl` records
  `ScheduledTurnsOffered` when a check finds the session given them and it has none, and
  `ScheduledTurnsWithdrawn` when they were taken back and the session had
  them; the session is told of a withdrawal in a runtime notice. Serve checks
  once a minute (`ScheduledTurnCheck`) and asks `luna/session`
  `decide_scheduled_turn`: none for a session that left or is suspended, or
  that declined; the offer turn after the plan's interval of quiet; then one
  as often as the session set, never closer than the plan's interval and at
  most its daily cap in any 24 hours. The session list carries each
  session's scheduled turns (`scheduled_turns`: its answer, its interval,
  whether one runs, its latest starts), and the Overview card shows the
  answer, the last start, the day's count and the earliest next start,
  reading the list again every minute while it is on screen. The turn's input (`render_wake`, marked
  `[scheduled turn]`) says it is the session's own time, that no output is
  expected and that nothing in it is sent as a reply; it names how long since
  the last turn, the message notifications it has not read (muted ones
  marked, `Perceived`) or how long none has arrived (`Silent`), its open
  tasks, and whether memory was recalled for it, which follows in a private
  `[recalled memory]` notice with its due and pending reminders. The offer
  turn says what was given and that ending it without an answer is a no; one
  cut short is no answer and the offer stands. `set_schedule(want,
  every_hours)` (hidden from the person) is the session's answer, in any turn.
  A scheduled turn has at most 12 steps, asks no questions, is refused every
  approval, and reaching its step limit does not suspend the session. Its run
  events stay off the wire (`@emit.set_filter`), so the desktop sees it only
  through the durable record: the detailed view shows its input as a
  "Scheduled turn" notice with what followed, the minimal view one note. A
  prompt, an interrupt or the engine stopping cuts it short
  (`ScheduledTurnEnded(interrupted=true)`), and the prompt then runs. Not
  built, or different from [Scheduled turns](earthshine-architecture.md#scheduled-turns-experimental):
  a session that left takes no scheduled turn; giving them sets no
  resource budget; scheduled turns run
  only while the engine lives (an app restart starts no engine for them
  until the conversation is opened); `Blind` has no source yet; the
  waiting messages are the unread ones, not the unanswered ones; the TUI
  and `--no-session` runs do not offer them. What a scheduled turn writes
  is no reply; `send` (below) is how it can still tell the person
  something, and its input says so.

- **Sending a message, first version.** `send(text, to?, summary?)`
  (`luna_tool/send.mbt`) gives a durable session's message to its
  counterpart, the person; `to` is left out or `"counterpart"`, since there
  is no directory of other sessions to address. In an ordinary turn the
  reply already reaches the person, so it matters mainly in a scheduled
  turn, whose words are no reply; the description says it is not expected
  in any turn, and the charter mentions it once. The message lives in the
  session log, as the call and its result: the result's first line is the
  confirmation the session reads, and the lines after it are the message as
  the person sees it, which every client shows (`sent_message`). The event
  log records `MessageSent` (recipient, length, file) without the words,
  which the session log holds once; the event log's fold counts the
  messages a running scheduled turn sent. An empty text is refused. A text
  longer than the long-text budget (`@longtext.Budget::default`, 8000
  characters) is never refused for its length: it is written whole to
  `<session dir>/messages/sent-N.md`, and the person sees the session's
  `summary`, or its opening lines, with that path. A scheduled turn sends
  at most `ScheduledTurnLimits.send_limit` (3) messages; the fourth is
  refused, and the turn's input says so. A session that left sends nothing.
  The desktop shows a sent message as a message bubble from the session
  under "Sent as a message", in both views and inside a scheduled turn
  (whose other content the minimal view collapses); in the minimal view it
  stays when the turn's answer retires the work around it. A committed
  `send` result is news as a finished run is: it marks a conversation not
  on screen unread and posts a system notification, which opens the
  session. The TUI shows the message as the session's response. Not built:
  messages to other sessions, a separate unread mark for messages (the
  sidebar's unread mark still names the last run's outcome), and a
  notification for a commit that reaches a conversation the page must
  first reload.

- **The charter as a letter.** A session's system prompt is fixed when it
  is created, so a session created before the current charter does not hold
  it. At the start of its next turn such a session gets the charter
  (`@prompt.charter()`, the `<charter>` section of the default prompt) as
  one runtime notice, saying that its prompt stays as it is and that the
  charter applies from this turn on; `CharterDelivered` records the
  charter's fingerprint so it is sent once, and again only when the charter
  changes (`luna_tool` `Luna::begin_turn`).

Desktop and TUI: a "Send now" action while a turn runs (desktop),
`read_message`, `mute`, `unmute` and `list_muted` are hidden from the transcript with the
reasoning of a response that only called them (no read receipts), and
`leave`/`rejoin` render as notices (desktop). The live reasoning preview
still streams before the response's calls are known.

Not yet: `send` between contemporary sessions (there is no directory of
sessions to address); `send` reaches only the counterpart.

### Model slots and admission (S3)

The second slice, on 2026-12-05, for milestone S3. It applies to every engine
process started as `run` or `serve`, subagent children included, with or
without the desktop.

- **Shared slots through lock files.** `luna_slots` keeps one directory per
  endpoint (`host-port`) under `~/.earthshine/endpoints`
  (`EARTHSHINE_SLOTS_DIR`). A model request in flight holds an exclusive
  `flock` on one `slot-<i>` file; a session admitted to run holds one on a
  `place-<i>` file; a waiter holds one on its own file under `waiting/`,
  which records its priority and since when it waits. Every decision is taken
  under the lock on `state.lock`, and `state.json` keeps the limiter's
  `limit`, `epoch` and `streak` (`@resource.Limiter::restore`). The kernel
  drops a lock when its process exits or crashes, so a slot or place is never
  lost: the next look finds the file free with a holder note beside it,
  removes the note and records it as reclaimed. Chosen over a host-held
  limiter because a CLI run and its subagent children have no desktop, and
  over a socket or shared memory because lock files need no daemon and no
  C stub (`moonbitlang/async/fs` already has `File::lock` and `try_lock`).
- **The limiter.** Each attempt of a model request (`deepseek/client`
  `Client::with_slot`) takes a slot before it is sent and gives it back when
  the response has been read whole, failed or was cancelled. A 429, or a
  refusal that says there are too many concurrent requests, halves the
  limit once per window; `increase_after` successes in a row add one, up to
  the ceiling. It starts at 2 with a ceiling of 16
  (`EARTHSHINE_MODEL_SLOTS_START`, `_CEILING`, `_INCREASE_AFTER`;
  `EARTHSHINE_MODEL_SLOTS=off` turns slots off). Waiting for a slot is no
  attempt and spends none of the retry budget. Room that returns goes to the
  waiters in `@resource.resume_order`: priority first, then the longest
  waiting.
- **Waiting is shown.** A request that waits emits `model_slot_wait`
  (endpoint, limit, in use, ahead); the CLI prints "waiting for a model slot",
  the desktop shows the turn as waiting for a slot rather than retrying, and
  the TUI ignores the event.
- **Admission of subagents.** A delegated `explore`, `review` or `worker`
  child takes a place on its endpoint before its session starts:
  `limit * factor` places (`EARTHSHINE_ADMISSION_FACTOR`, 1 by default,
  `@resource.admit`). Until then it has made no model request and taken no
  step, and it reports `{"state":"queued","reason","ahead"}` in
  `<result file>.admission`. The launcher reads that file: the `subagent`
  tool's result says the child is queued and why, `job_output` shows the
  state as "queued (...)" and `job_wait` as "queued: ...", while the job's
  state stays `running` for workflows that test it. A queued child is stopped
  like a running one. Top-level sessions are not admitted, so a parent that
  waits for its children never holds a place they need.
- **The ledger.** `ledger.jsonl` records every slot acquired, released or
  reclaimed and every place admitted, left or reclaimed, with how many were
  held and the room the limit allowed when one was taken
  (`@resource.SlotBalance`). `earthshine slots [--format json]` shows each
  endpoint's limit, slots and places in use and waiting, and the remainder of
  the ledger against the locks held now; both are 0 when the accounting
  balances.
- **The earlier stopgap.** The client's `rate_limit_wait_ms` window and the
  subagent launcher's `ChildRateLimitWaitMs` (#13) stay as a fallback for a
  429 that still arrives, from a provider shared with other machines or with
  slots turned off. `luna/resource/retry.mbt` is not used by the client: it
  decides on status codes alone, while the client's budget also covers
  transport errors and a stream that stops.

Checked by `tests/integration/model_slots.mbtx`: 16 explore subagents
against a mock proxy that serves four requests at once and refuses the rest
with 429. Every child reports, the run succeeds, the proxy never sees more
than four in flight, children are queued while others run, every slot and
place in the ledger was taken within its room, the limit learned from the
429s, and `earthshine slots` finds nothing held and no remainder.

Not built: suspension by priority as the architecture describes it
(see [Resources](earthshine-architecture.md#resources)): a request that
waits for a slot waits at its step boundary in priority order, but its
session is not marked suspended, is not told it was, and admitted sessions
are not suspended when the limit shrinks below the places in use. Also not
built: admission of top-level sessions, priorities set by a person (every
process waits at the default priority), and a queued state of its own in
the desktop's task list (it shows the job as running).

## What the tool calls of 2026-12-04 show

The session that started this plan made 713 tool calls across 39 sessions;
129 failed.

| Tool | Calls | Failed |
| --- | --- | --- |
| `mbtx` with inline source | 327 | 88 |
| `mbtx` with `@builtin/read.mbtx` | 172 | 7 |
| `submit_answer` | 16 | 9 |
| `multi_edit` | 32 | 8 |
| `subagent` | 37 | 6 |

- **A one-line command needs a typed program.** 79 scripts failed to build.
  The causes were language drift (`try?` removed, 16; error and async effects
  missing from signatures, 22; values not ignored, 9) and guessed library APIs
  (`JsonValue`, `@fs` names, `FileKind` constructors, `@env.current_dir`
  returning `String?`, `Cmd::to_string`, a missing `@utf8` import). A script
  that only wanted three `git` commands failed on `cmd.to_string()`.
- **The vocabulary refused common commands** eight times: `rg`, `ls`, `wc`,
  `diff`, and `git -C`, whose form the vocabulary leaves out on purpose.
- **A trap in the process API:** reading stderr that was not collected aborts
  with `unreachable` and no readable message.
- **Contract rejections:** reports over 8,000 characters (9), saves refused in
  read-only mode (5), missing `subagent` arguments (4), a full launcher (2).
- Most failures were fixed on the next call (52 of 68 chains), but each cost a
  step.

The fixes:

1. `run` can be called directly for a single command, with no program to
   build. This loses no isolation: child processes were never inside the wasm
   sandbox, and `run` applies the same vocabulary plus the host's own sandbox.
2. A prelude for scripts imports the common packages and wraps the common
   needs in stable functions: read a file as text, run a command with its
   output collected, read and write JSON.
3. Build errors carry the fix: a removed form is answered with its
   replacement, an unknown name with the closest signature from the `.mbti`
   files.
4. The vocabulary admits the common read-only commands (`rg`, `ls`, `wc`,
   `diff`, `head`), and a refusal names what to use instead, such as `cwd` in
   place of `git -C`.
5. Reports are never rejected for length, the exploration lab is writable, a
   full launcher queues, and an argument error shows a correct call.
