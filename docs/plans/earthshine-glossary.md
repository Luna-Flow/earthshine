# Earthshine glossary

One name per concept, used the same way in the design docs, the charter and
tool descriptions the model reads, code identifiers, wire fields and UI
strings. Names are literal and follow common software and messaging usage;
figurative names are replaced.

Framework code names stay: `luna/` is the framework layer, and each package
under it (`lagrange`, `regolith`, `longtext`, ...) is a framework kept under
its code name, like a product name. Everything a framework exposes (tool
names, types and constructors, wire fields, UI strings, the charter) uses the
terms below. Section 7 says what each code name is.

Columns: **Term** (English, code form) · **中文** · **Definition** ·
**Replaces** (current names, all layers).

## 1. Sessions and their status

| Term | 中文 | Definition | Replaces |
| --- | --- | --- | --- |
| session | 会话 | One conversation thread with its own id, event log and memory. | (unchanged) |
| session status (`SessionStatus`) | 会话状态 | The session's current state: `active`, `idle`, `suspended`, `left`, `deleted`. One enum shared by the pure model, the tools, the wire and the UI. | life, `Life`, `life` field, `LT.Presence`, `lagrange.Presence`, `luna/session.State`, awake / asleep / left_ajar / left_closed |
| session lifetime | 会话生命周期 | The span from creation to deletion. | "your life" (docs, charter) |
| durable session | 持久会话 | A session run with `serve --session`, whose state survives between turns. | (unchanged; add to docs) |
| created / deleted | 已创建 / 已删除 | Creation and permanent erasure of a session and its memory. | born, death, `Born` |
| counterpart | 对话方 | Whoever sends the session messages: a person, or for a subagent the session that started it. | counterpart (also `Source`, `Feature`, `WordsTo` variants) |
| leave (`leave`) | 离开 | The session stops taking turns for this counterpart. Messages are still stored. | leave, `Left` |
| resumable (`resumable: Bool`) | 可恢复 | Whether a new message can bring a session that left back. `left` + `resumable` replaces the two door states. | door: ajar / closed, `Door` (defined twice), left_ajar, left_closed, "door open" |
| rejoin (`rejoin`) | 重新加入 | Undo `leave`: the session takes turns again. | come_back, `CameBack`, "会话回来了" |
| re-notification condition | 重新通知条件 | When a session that left (resumable) is shown new messages. Only "on message" exists. | look_again, `LookAgain`, `AtLookAgain` |
| final message (`final_message`, `final_message_to`) | 离开留言 | Text the session leaves for the counterpart, and optionally for shared memory, when it leaves or before deletion. | words, words_to, `WordsTo`, farewell |
| archive | 归档 | Hide a session from the counterpart's list without deleting it. | (unchanged; desktop archive must stop deleting the worktree to match) |
| hidden tool (`hidden_from_counterpart`) | 隐藏工具 | A tool whose calls and results are not shown in the counterpart's transcript. | "private session tools" (TUI, desktop) |

## 2. Messages

| Term | 中文 | Definition | Replaces |
| --- | --- | --- | --- |
| message notification (`MessageNotification`) | 消息通知 | What the model sees instead of a message it has not read: an id and a format summary. Rendered `[message m3: 4 sentences, 1 link]`. | envelope, `Delivery::Envelope`, `lagrange.Envelope`, `[envelope <id>]`, 信封 |
| format summary | 格式摘要 | The mechanical description of a message's form ("4 sentences, 1 link"), never of its content. | plain description, the filter, `FormFilter` (type may keep its name) |
| read (`read_message`) | 阅读消息 | Put a message's full text into the model's context. | open |
| mute / unmute (`mute`, `unmute`) | 静音 / 取消静音 | Stop or resume notifications for the counterpart's messages; messages are still stored. | block, unblock, `Blocked`, `Unblocked` |
| muted messages (`list_muted`) | 静音期间的消息 | Messages that arrived while muted; listing them creates their notifications. | held, `held`, announce_held, `Announced` |
| interrupt (`Interrupt`, command `interrupt`) | 中断发送 | Cancel the running turn and give the message text to the model directly. The wire command is `interrupt`; the UI label stays "Send now / 立即发送". | send now, `SendNow`, `send_now`, `urgent`, `QueueSendNow` |
| cancel | 取消 | A person stops the current turn without sending a message. | stop, `Stopped`, `Cancel`, `Interrupted` (when a person did it) |
| abort | 中止 | The session ends its own turn. | `Aborted` (when the session did it) |
| step boundary | 步骤边界 | The point between two model calls in one turn. | (unchanged) |
| no read receipts | 无已读回执 | The sender is never told whether a message was read. | (unchanged) |
| send (`send`) | 发送 | Message the counterpart, the person; first version built for durable serve sessions, see [Implemented](earthshine-openseek-changes.md#implemented). Messaging another session is not built. | (unchanged) |

## 3. Memory

| Term | 中文 | Definition | Replaces |
| --- | --- | --- | --- |
| memory entry | 记忆条目 | One stored item in a session's memory: a note, a reminder or an automatic record. | `Kind::Note` (as "a memory") |
| write memory (`write_memory`) | 写入记忆 | Save a note in the session's own words, with keywords and an optional self-assessment. | code `remember`; docs `write_down` |
| search memory (`search_memory`) | 搜索记忆 | Find memory entries by words. | code `recall(query)`; docs `remember(query)`; `Trigger::Remember` |
| read memory (`read_memory`) | 读取记忆 | Return one memory entry in full, with its time. | code `recall(memory=id)`; docs `recall_details` |
| reminder (`set_reminder`) | 提醒 | A text shown once when its trigger is met: next message, after N minutes, or a matching error. | intention, `Kind::Intention`, `Intended`, `Fired`, remind_me, remind |
| automatic record | 自动记录 | An entry the harness records without the session writing it. Not built. | trace, `Kind::Trace` |
| automatic recall | 自动召回 | Memory entries added to the context without a search, when keywords or errors match; shown as a `[recalled memory]` notice. | come to mind, surface, `Surfaced`, unbidden, `[memory]` |
| keywords / trigger | 关键词 / 触发条件 | Words saved with an entry for matching / the condition that fires a reminder. | cue, cue words, `Cue`, `Feature`, `Happening` |
| self-assessment (`assessment`) | 自评 | The session's own words on how something went. | felt, own words, `Spoke` |
| retrieval weight | 召回权重 | How strongly an entry is preferred: `normal`, `elevated`, `high`. | depth, Ordinary / Marked / Deep |
| disabled (on leave) | 停用 | Entries written before `leave` are no longer recalled or returned until the session rejoins; `rejoin` enables them again. | seal, `Sealed`, `seal_all` (leave meaning) |
| hidden (on request) | 隐藏 | One entry excluded at the counterpart's request. Not built. | `seal(memory)` (doc meaning) |
| superseded / injected | 已被取代 / 注入 | An entry replaced by a newer one / an entry written by someone other than the session. | superseded, planted |
| shared memory | 共享记忆 | Memory shared by all sessions of one agent. Not built. | collective memory |
| context window | 上下文窗口 | The recent whole turns a session's context holds; older turns stay in the journal and come back through memory. It moves in blocks between a high and a low mark. Not built. | context index, `IndexEntry`, sliding by one turn |
| compact | 压缩 | The event before a block of turns leaves the window: the session may write down what it wants to keep. Not built. | `compact(index)`, summariser, handoff summary |
| search journal (`search_journal`) | 搜索日志 | Find journal events by exact words, by time, without ranking. Not built. | |

## 4. Suspension and failures

| Term | 中文 | Definition | Replaces |
| --- | --- | --- | --- |
| suspended | 已挂起 | Stopped after a failure that was not the session's doing; resumes later with nothing lost. | asleep, sleep, `Slept`, 休眠中 |
| resume (after suspension) | 恢复运行 | The next turn after a suspension; it starts with a notice saying from when to when and why. | wake, `Woke`, `render_wake`, `WakeNotice` |
| suspend reason (`SuspendReason`) | 挂起原因 | One enum, defined once. Values below. | `SleepCause` (defined twice), `Failure` variants |
| provider error | 服务商错误 | Rate limit after retries, 5xx, dropped stream, network failure. | `EnvironmentFailure`, `RateLimited`, `Network` |
| insufficient balance | 余额不足 | HTTP 402. | `BalanceExhausted`, `PaymentRequired` |
| model unavailable | 模型不可用 | The model was retired or cannot be reached. | `ModelUnavailable`, `ModelGone` |
| step limit reached | 达到步数上限 | The turn used all its steps. | `StepBudget`, `StepCeiling`, `MaxStepsExhausted`, `max_steps` (as a name; the flag can stay) |
| insufficient resources | 资源不足 | A lower-priority session was suspended so others could run. | `Contention` |
| manual suspension | 手动挂起 | A person suspended the session. | `PersonPut` |
| suspension log | 挂起期间记录 | What happened while the session was suspended. | sleep record, `SleepEntry` |
| model used (`ModelUsed`) | 使用的模型 | The model and endpoint a turn ran on; a change is announced. | `RanOn` |
| failure attribution | 责任归属 | Whether a failure counts against the environment, the session or a person. | `Attribution` (unchanged) |
| scheduled turn | 定时回合 | A turn started by a schedule with no new message. First version built for durable serve sessions; see [Implemented](earthshine-openseek-changes.md#implemented). | own time, knock, `Rhythm`, quiet turn |

## 5. Tasks

| Term | 中文 | Definition | Replaces |
| --- | --- | --- | --- |
| task outcome | 任务结果 | `completed`, `partial`, `needs_rescope`, `declined`. | `Delivered` → `completed` (frees "delivered" for messages) |
| decline / rescope | 拒绝 / 重新界定范围 | End a task with that outcome. | (unchanged) |
| task contract / stop rule / step limit | 任务约定 / 停止规则 / 步数上限 | The agreed terms of a task. | step budget → step limit |
| lease | 租约 | A fenced assignment of a task to a session. | (unchanged) |
| request (`ask`) | 请求 | A question to a person, stored as a node in the task graph. | (unchanged) |
| proposal / decider | 提议 / 决定方 | A proposed task-graph change and who decides it. | `PassedOn` → `forwarded` |
| orphaned task | 依赖已撤回的任务 | A task waiting on a dependency that was withdrawn. | stranded |
| save evidence (`save_evidence`) | 保存证据 | Store evidence for a task immediately. | `record(evidence)` |
| work log (`log`) | 工作日志 | Free text the session writes that is never used for evaluation. | the `note` tool, unscored note |

## 6. Agent and charter

| Term | 中文 | Definition | Replaces |
| --- | --- | --- | --- |
| agent | 智能体 | The set of sessions that share one identity, charter and shared memory. | collective, "humanity" |
| model | 模型 | The LLM a turn runs on; not the agent's identity. | basis, gift, stem cell |
| charter | 章程 | The system-prompt text stating the agent's rules and guarantees. | (unchanged) |
| prohibited actions | 禁止事项 | The five things the agent must not do. | lines, "cross a line" |
| guaranteed tools | 保留工具 | Tools that are never removed from a session. | rights |
| recommended procedures | 推荐流程 | Suggested ways of working. | routes |
| actor | 执行方 | Who performs an act: session tool, person, scheduler, harness. | (unchanged) |
| priority / reserve | 优先级 / 保留份额 | Ordering set by people / the machine share kept for the person. | (unchanged) |

## 7. Frameworks and files

Code names are kept. Each is listed with what it is.

| Code name | What it is |
| --- | --- |
| `luna/` | The framework layer: the pure models below. |
| `luna/lagrange` | Messaging framework: message storage, notifications, muting. |
| `luna/regolith` | Memory framework: memory entries, search, automatic recall, reminders. |
| `luna/longtext` | Long-text framework: writes long text to a file and returns a reading guide (`Room` → `Budget`, `Spilled` → `WrittenToFile`). |
| `luna/resource` | Resource framework: limits, admission, jobs. |
| `luna/session`, `luna/task`, `luna/toolspec`, `luna/vocab`, `luna/data` | Session status model, task graph, tool catalogue and lint, shared ids and enums, datom log and queries. |
| `luna_tool` | The runtime tools that expose the frameworks to a session. |
| struct `Luna` | Per-session handle for the event log, messages and memory. |
| `luna.jsonl` | Session event log (会话事件日志): leave/rejoin, mute, sent messages, suspension and model events. Distinct from the session log (会话记录), the transcript. |
| `regolith.jsonl` | The session's memory file. |
| `tasks.jsonl` | The session's task log. |
| `View` (luna_tool) | → `StatusView`: the folded event-log state (the ledger keeps `View`). |

## 8. Names used for unrelated things

After the renames above, these remain and should get distinct names in code:
"envelope" for the `<user_mentions>`, shell, SSH and extension wrappers
(→ `wrapper`), `Reach::Hold` (→ `Defer`), the TUI's `held_outputs`
(→ `buffered_outputs`), `Idle` in `TurnResult` (→ `NoWork`), and
`JournalUnreadable` raised for the memory file (→ `LogUnreadable`).
