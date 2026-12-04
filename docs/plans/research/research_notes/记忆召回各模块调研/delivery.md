# Where and when recalled memory enters an agent's context (delivery)

Scope: injection points that real systems use for recalled memory or other context arriving late, and what each one costs in reasoning quality, interruption and prompt caching. Written for regolith, whose plan delivers memory three ways: in the lease context before step 1, through a mailbox at the next step boundary, and as the result of a search tool call. Everything is appended at the end of the context. Research date 2026-12-04. Where a source is a vendor doc, the mechanism is as the vendor documents it, not independently verified.

## 1. How do systems inject context mid-run, and in what role?

### Takeaway
Most production systems use one of four carriers: (a) a "user"-role message placed after the system prompt, holding memory files (Claude Code CLAUDE.md); (b) a wrapper tagged as system information, attached at the point where an event fired, usually next to a tool result (Claude Code hooks' `additionalContext`); (c) an ordinary `tool_result` returned by a memory or search tool (Anthropic memory tool, Letta archival/recall search); (d) memory blocks rendered into the system prompt and edited in place (Letta core memory). The first three only append. The fourth rewrites the prefix, and Letta openly accepts a cache miss on every turn with an edit.

### Cited Findings
**Claude Code: memory files**
- CLAUDE.md "is delivered as a user message after the system prompt, not as part of the system prompt itself." Instructions meant for the system prompt itself go through `--append-system-prompt` at launch — [Claude Code memory docs](https://code.claude.com/docs/en/memory)
- CLAUDE.md files in ancestor directories load at launch. A subdirectory CLAUDE.md loads on demand, the first time Claude reads, writes or edits a file in that subdirectory (lazy, appended mid-run) — [Claude Code memory docs](https://code.claude.com/docs/en/memory)
- Auto memory: the first 200 lines or 25KB of `MEMORY.md` load at session start. Topic files are not preloaded: Claude reads them "on demand using its standard file tools", so they arrive as tool results — [Claude Code memory docs](https://code.claude.com/docs/en/memory)
- After `/compact`, the project-root CLAUDE.md is re-read from disk and re-injected. Nested CLAUDE.md files and path-scoped rules come back only on demand — [Claude Code memory docs](https://code.claude.com/docs/en/memory)

**Claude Code: hooks**
- The hook reference names where each event's `additionalContext` lands:
  - SessionStart and SubagentStart: before the first prompt.
  - UserPromptSubmit: "alongside the submitted prompt".
  - PreToolUse, PostToolUse, PostToolUseFailure and PostToolBatch: "next to the tool result".
  - Stop and SubagentStop: at the end of the turn, and the conversation continues.
  - PostModelSwitch: with the next request.
  — [Claude Code hooks reference](https://code.claude.com/docs/en/hooks)
- Claude Code "wraps the string in a system reminder" and inserts it at the point where the hook fired. It is not shown as a chat message. Each string is capped at 10,000 characters; anything longer is saved to a file and Claude gets the path plus a preview of up to 2,000 characters — [Claude Code hooks reference](https://code.claude.com/docs/en/hooks)
- Hook text is saved in the transcript and replayed on resume, not re-run, so values such as timestamps can go stale. The docs advise stating facts. Text framed as out-of-band system commands "can trigger Claude's prompt-injection defenses" — [Claude Code hooks reference](https://code.claude.com/docs/en/hooks)

**Anthropic memory tool (API)**
- The tool runs client-side. Memories reach the model only as `tool_result` blocks answering `view` calls. When the tool is enabled, the API itself adds an instruction to the system prompt: "ALWAYS VIEW YOUR MEMORY DIRECTORY BEFORE DOING ANYTHING ELSE", followed by an "ASSUME INTERRUPTION" protocol. Recall is therefore driven by the model, and the first call happens at the start of the task — [Anthropic memory tool docs](https://platform.claude.com/docs/en/agents-and-tools/tool-use/memory-tool)
- Commands: view (with `view_range`; text views are truncated past 16,000 characters), create, str_replace, insert, delete, rename. The docs advise capping how much `view` returns and expiring files nobody has accessed — [Anthropic memory tool docs](https://platform.claude.com/docs/en/agents-and-tools/tool-use/memory-tool)

**Letta / MemGPT**
- Memory blocks are "simply prepended to the agent's prompt" as XML-like `<memory_blocks>`, each carrying a character limit (`chars_current` / `chars_limit`). Writing `value` "completely replaces the entire block content". Shared blocks use last-write-wins. Blocks can be marked `read_only` — [Letta memory blocks docs](https://docs.letta.com/guides/agents/memory-blocks)
- Letta exposes a manual "recompile" of an agent's or conversation's system prompt, with `dry_run` and `update_timestamp` flags. The system prompt is therefore a compiled artefact that is rebuilt after memory changes — [Letta recompile API](https://docs.letta.com/api/python/resources/agents/methods/recompile/index.md)
- A third-party code review says that after memory tools run, the runtime calls `update_memory_if_changed_async()` and rebuilds the system prompt. This is secondary and pinned to one commit — [zby review of Letta](https://zby.github.io/commonplace/agent-memory-systems/reviews/letta/)

**OpenHands**
- Keyword microagents (now called "skills") "are only loaded when a prompt includes one of the trigger words". The docs name no role and no insertion point — [OpenHands keyword microagents](https://docs.openhands.dev/usage/prompting/microagents-keyword)

**LangGraph**
- `interrupt()` pauses inside a node. The checkpointer persists the state, and `Command(resume=...)` resumes it. On resume, "the runtime restarts the entire node from the beginning", so side effects before the interrupt must be idempotent. Interrupts are a human-in-the-loop pause, not a way to inject context into a running LLM call — [LangGraph interrupts](https://docs.langchain.com/oss/python/langgraph/interrupts)

**DeepSeek V4.1 prompt format**
- The V4.1 release ships no Jinja chat template. Its `encoding.py` reference has tests for "mid-conversation system messages", so the format supports a system message partway through a conversation. Production encoding is done by the `deepseek-recipe` Rust libraries — [DeepSeek-V4.1-Flash model card](https://huggingface.co/deepseek-ai/DeepSeek-V4.1-Flash)

### Inferences
- Two systems converge on the same rule: put stable material early, and deliver anything triggered by an event as an appended message attached to an event the model already expects (a prompt or a tool result). The two are Claude Code's hook design and the memory tool's "recall arrives as a tool result" design. regolith's three points (lease context, step-boundary mailbox, search tool result) map onto Claude Code's three carriers: SessionStart/CLAUDE.md, hook reminders and on-demand file reads.
- Letta is the only surveyed system that edits memory in the prefix. It trades cache hits for having current core memory at the position of highest priority.
- Claude Code's note about prompt-injection defenses applies to a mailbox too. Messages delivered there should state facts with provenance (sender, source, time) rather than issue system-voiced commands.

### Gaps
- Codex: I found no primary source for how AGENTS.md is injected (developer message, user message or system prompt). Only a DeepWiki page claims system prompt, and it is unverified. The official [AGENTS.md guide](https://developers.openai.com/codex/guides/agents-md) covers only discovery and precedence.
- I found no official doc on how OpenHands places microagent content in the message list. That would need a reading of the source.
- I fetched no Letta doc on heartbeats (`request_heartbeat`). The MemGPT architecture page I fetched does not cover them.

## 2. Delivery at a step boundary vs. interrupting the model

### Takeaway
Every surveyed system delivers late messages at a boundary: the next step, the next turn, or next to the next tool result. None preempts a model call while it generates. DeepSeek's own harness delivers agent-to-agent messages to a running agent "at its next step" and starts a turn for an idle agent. I found no published study that measures harm from injecting text in the middle of a step. The case for boundary delivery rests on the API contract (reasoning must be passed back intact) and on design convention, not on experiments.

### Cited Findings
- deepseek-harness subagent doc:
  - Delivery: "A running target receives it at its next step; an idle target starts a turn."
  - Browser prompts have two modes. "Queue delivery targets a later turn; steer delivery targets the nearest step."
  - Interrupting keeps "Unclaimed pending inbox work"; "claimed work is not requeued".
  - "Cancellation never retracts an accepted message."
  — [deepseek-harness subagent.md](https://github.com/deepseek-ai/deepseek-harness/blob/master/docs/subsystems/subagent.md)
- The same doc separates `relay` messages ("content the sender chose", with the sender's session id) from `subagent-settled` notices (the manager's account of how the child ended). Provenance is part of the message type. It names no chat role — [deepseek-harness subagent.md](https://github.com/deepseek-ai/deepseek-harness/blob/master/docs/subsystems/subagent.md)
- deepseek-harness agent-team doc:
  - The team mailbox is a history of messages. Team "never delivers their pending records".
  - "Task changes do not end inbox waits, add inbox messages, or start idle agents." Agents must "send an explicit message when an agent needs to act".
  - The feature is experimental and off by default.
  — [deepseek-harness agent-team.md](https://github.com/deepseek-ai/deepseek-harness/blob/master/docs/subsystems/agent-team.md); experimental npm package [@deepseek-ai/dsh-experimental-agent-team](https://www.npmjs.com/package/@deepseek-ai/dsh-experimental-agent-team) notes the mailbox is not cross-process exactly-once
- Claude Code's mid-run carriers fire only at lifecycle boundaries: prompt submit, before or after a tool, end of turn, model switch — [Claude Code hooks reference](https://code.claude.com/docs/en/hooks)
- LangGraph's pause is likewise node-scoped, and the node is re-executed on resume — [LangGraph interrupts](https://docs.langchain.com/oss/python/langgraph/interrupts)

### Inferences
- For DeepSeek in thinking mode with tools, the only safe insertion points are between the end of an assistant message (reasoning, content and tool_calls, passed back whole) and the next request. A "step boundary" in regolith should mean exactly that: after the tool results for the step are appended, before the next model call. Delivering there is equivalent to deepseek-harness "steer".
- The deepseek-harness "task changes do not wake agents" rule backs a regolith choice: a change in the memory store should not by itself push into a running agent. Only an explicit mailbox message, or the agent's own search, should bring it in.
- Placement among tool results: the order "tool results for every tool_call, then the injected note" keeps assistant→tool pairing intact. Claude Code puts its hook reminders "next to the tool result" for this reason.

### Gaps
- The task named a "DeepSeek V4.1 Agent Team mailbox" in the V4.1 report. The V4.1-Flash model card I fetched says nothing about Agent Team or a mailbox. What I found lives in deepseek-harness (DSH) docs and experimental packages. Some community plugins target `deepseek-v4`, not V4.1. Treat "V4.1 mailbox" as a harness feature, not a model-report feature, unless a V4.1 report PDF confirms otherwise.
- I did not fetch Anthropic's interleaved-thinking docs, so its exact guidance on content between tool calls is not quoted here.
- I found no paper or vendor note measuring reasoning loss from mid-step interruption or injection. This is an open empirical question.

## 3. Prompt caching: mechanisms and keeping the prefix stable

### Takeaway
All three providers cache an exact prefix. A one-token change invalidates everything after it. Anthropic and OpenAI price cached reads at roughly 5–10% of the base input price, or lower on some models. DeepSeek caches automatically on disk at request boundaries and fixed intervals. Appending keeps the cache. Editing earlier content (Letta blocks, context editing, clearing) costs a re-write from the edit point onward. Manus calls KV-cache hit rate the single most important metric for a production agent.

### Cited Findings
**Anthropic**
- Prefix order is tools → system → messages. A change at one level invalidates that level and every later one. Each request allows up to 4 breakpoints. A breakpoint looks back over at most 20 blocks.
- TTL is 5 minutes by default, refreshed when the cache is used; `"1h"` is optional.
- Writes cost 1.25x (5m) or 2x (1h). Reads cost 0.1x; Opus 5.5 and Sonnet 5.5 read at 0.05x, Fable and Mythos 5.x at 0.025x.
- Minimum cacheable prompt is 512–4,096 tokens depending on the model.
- Automatic caching moves a single breakpoint forward as the conversation grows.
- Thinking blocks cannot carry `cache_control` but are cached as part of the passed-back content.
- On models without preserved thinking, non-tool-result user content strips earlier thinking and invalidates the messages cache. Newer models preserve thinking, so the cache stays valid.
— [Anthropic prompt caching](https://platform.claude.com/docs/en/build-with-claude/prompt-caching)

**OpenAI**
- Caching is automatic. "Cache reuse requires the entire rendered prefix to match."
- Minimum 1,024 tokens. Earlier models report hits in 128-token increments; GPT-5.5 has implicit breakpoints every 2,048 tokens; GPT-5.6+ adds explicit breakpoints.
- Routing uses a hash of the initial tokens plus an optional `prompt_cache_key`.
- Retention is about 5–10 minutes in memory, or up to 24h extended. Cached input is "discounted up to 95%". `cached_tokens` is reported in usage.
- Static content goes first; timestamps and user-specific data go last.
— [OpenAI prompt caching guide](https://developers.openai.com/api/docs/guides/prompt-caching)

**DeepSeek**
- The disk cache is on by default. A hit requires a request to "fully match" a cache prefix unit.
- Units are created at request boundaries (end of user input, end of model output), at detected common prefixes, and at fixed token intervals.
- Example: `A+B` then `A+B+C` hits `A+B`. `A+C` misses, but `A` persists.
- It is "best-effort", takes seconds to build, and is cleared "within a few hours to a few days".
- Usage reports `prompt_cache_hit_tokens` and `prompt_cache_miss_tokens`.
— [DeepSeek context caching](https://api-docs.deepseek.com/guides/kv_cache)

**Manus**
- Input-to-output token ratio is about 100:1. Cached and uncached Sonnet input cost $0.30 vs $3 per MTok, a 10x difference.
- Rules: no second-precision timestamp at the start of the system prompt; keep context append-only; serialize deterministically (JSON key order); place breakpoints explicitly, at least at the end of the system prompt; with vLLM, enable prefix caching and route requests by session id.
- Mask tool logits instead of adding or removing tools mid-task, because removal invalidates the cache and leaves dangling references.
— [Manus, Context Engineering for AI Agents](https://manus.im/blog/Context-Engineering-for-AI-Agents-Lessons-from-Building-Manus)

**Letta (cost of in-place edits)**
- Block edits "invalidate the cache for that single turn". The cache recovers on the next turn with no edits. Mitigations: sleeptime agents that write memory asynchronously while the agent is idle, batched writes, and archival memory, whose writes don't touch the cached context. This is a staff forum answer, not formal docs — [Letta forum](https://forum.letta.com/t/breaking-prompt-caching/149)

### Inferences
- regolith's append-only plan matches the guidance of every provider and of Manus. Rough per-provider cost of a memory delivery:
  - Lease context before step 1: paid once and cached thereafter.
  - Mailbox append: only the new tokens are uncached, plus one cache write on Anthropic.
  - In-place edit of a pinned memory block near the top: invalidates the whole history after it, which may be 100k+ tokens on a long run.
- The three deliveries do not cost the same per call:
  - On DeepSeek a cache unit forms at each request boundary, so an append-only history hits automatically with no breakpoint management.
  - On Anthropic, automatic caching or a moving last breakpoint is needed, and the 20-block lookback means a single large burst of appended blocks can fall outside the lookback window.
- Serialization must be deterministic: rendering recalled memory with stable key order and no wall-clock time inside it. Otherwise identical recalls produce different bytes and defeat both DeepSeek's common-prefix detection and Anthropic's hash.
- If the tool list differs per lease (for example, a search tool that only some leases get), fix it at lease start. Do not toggle it mid-run, per Manus and Anthropic's rule that "tool definitions invalidate everything".

### Gaps
- DeepSeek's cache doc does not state the fixed-interval size or hit/miss pricing; pricing is on a separate page I did not fetch.
- I found no published measurement of the cost of in-place block edits beyond Letta's qualitative forum answer.

## 4. DeepSeek thinking mode with tools: passing reasoning back, and injecting between tool calls

### Takeaway
In thinking mode, if the request includes `tools`, `reasoning_content` must be passed back in all later requests, including turns with no tool call. Otherwise the API returns 400. Earlier turns' reasoning is concatenated into the context. Without tools, reasoning sent back is ignored and dropped. The docs show user messages appended after a complete assistant + tool exchange, and say nothing about inserting messages between an assistant tool_call message and its tool results.

### Cited Findings
- With tools, `reasoning_content` "must be fully passed back to the API in all subsequent requests", "even for turns where the model did not perform a tool call". If it is missing, the API returns 400 — [DeepSeek thinking mode](https://api-docs.deepseek.com/guides/thinking_mode)
- Across user turns, reasoning from previous turns "will be concatenated into the context". Within a tool loop, passing it back lets the model "continue its previous reasoning" — [DeepSeek thinking mode](https://api-docs.deepseek.com/guides/thinking_mode)
- Without tools, passed-back reasoning "will be ignored and will not be concatenated into the context" — [DeepSeek thinking mode](https://api-docs.deepseek.com/guides/thinking_mode)
- The sample appends the whole assistant message (content, reasoning_content, tool_calls), then `role: "tool"` results with matching `tool_call_id`, then a new user message for the next turn — [DeepSeek thinking mode](https://api-docs.deepseek.com/guides/thinking_mode)
- The V4.1 encoding reference has test cases for "mid-conversation system messages" and supports reasoning effort 1–100 — [DeepSeek-V4.1-Flash model card](https://huggingface.co/deepseek-ai/DeepSeek-V4.1-Flash)
- On Anthropic: clearing thinking invalidates the cache "at the point where clearing occurs". Models with preserved thinking are never invalidated by server-side context management, but client-side edits to earlier turns can invalidate them — [Anthropic context editing](https://platform.claude.com/docs/en/build-with-claude/context-editing)

### Inferences
- Safe pattern for regolith on DeepSeek:
  1. The assistant message (reasoning_content, content and tool_calls) goes back byte-identical.
  2. All `tool` results for that message follow.
  3. Then the mailbox delivery is appended: as a user message, as a mid-conversation system message (the V4.1 encoding supports one), or folded into a tool result.
  Never splice anything between a tool_call message and its results.
- Whether a user message after tool results changes how V4/V4.1 treats earlier reasoning (as with Anthropic's older "non-tool-result user content strips thinking") is not documented. The docs say only that, with tools, prior reasoning is concatenated. Delivering through a tool result (the search-tool path) is the one channel that is unambiguously part of the same turn.
- Because reasoning accumulates in context with tools on, it is the largest growth term. An eviction policy must not rewrite it in place, or it loses both the cache and the 400-safety.

### Gaps
- No DeepSeek doc says how a user or system message between tool rounds affects what counts as "the turn" for reasoning concatenation, or whether reasoning before such a message is still used. A test against the API with `deepseek-recipe` encoding is needed.

## 5. Position effects: where injected memory is used most

### Takeaway
Models use information at the beginning and end of the context best, and in the middle worst. With 20 documents, GPT-3.5-Turbo answered correctly 75.8% of the time when the answer sat first, 53.8% when it sat in the middle, and 56.1% with no documents at all (closed-book). Recitation at the end of the context (Manus todo.md) and just-in-time retrieval (Anthropic) are the practical answers. Both favour appending recalled memory late, close to the point of use.

### Cited Findings
- Performance is highest when information is at the "beginning or end of the input context" and "significantly degrades" in the middle, "even for explicitly long-context models" — [Liu et al., Lost in the Middle (arXiv 2307.03172)](https://arxiv.org/abs/2307.03172)
- GPT-3.5-Turbo with 20 documents: 75.8% with the answer at position 0, 53.8% at position 9, 56.1% closed-book. Middle placement scored below having no documents. Models tested: Claude-1.3 (and its 100K variant), GPT-3.5-Turbo (and its 16K variant), MPT-30B-Instruct and LongChat-13B; GPT-4 on a subset. Placing the query both before and after the documents "minimally affects" multi-document QA. The base MPT-30B is also U-shaped, so instruction tuning does not explain the shape — [Liu et al., HTML full text](https://arxiv.org/html/2307.03172)
- Manus rewrites a todo.md throughout a task (tasks average about 50 tool calls). This pushes the global objective into the recent end of the context and counters lost-in-the-middle drift — [Manus blog](https://manus.im/blog/Context-Engineering-for-AI-Agents-Lessons-from-Building-Manus)
- Anthropic: "context rot" degrades recall gradually as the window fills; context should be treated as "a finite resource with diminishing marginal returns". Anthropic recommends just-in-time loading via references (paths, queries) plus a hybrid preload, as Claude Code does with CLAUDE.md upfront and glob/grep on demand — [Anthropic, Effective context engineering](https://www.anthropic.com/engineering/effective-context-engineering-for-ai-agents)

### Inferences
- Lease-context memory sits at the start, a privileged position, but sinks into the middle as the run grows. Recency then favours mailbox and search-result deliveries. For long leases, regolith could re-deliver a short, stable pointer or summary of key lease memories near the end, as Manus recites its todo list. Appended recitation still preserves the cache.
- The finding that middle placement can score below closed-book means a recall that is irrelevant or badly placed can do harm, not just nothing. Recall precision matters as much as recall delivery.

### Gaps
- The numbers come from 2023 models. I did not fetch newer follow-ups that measure position effects on 2025–2026 long-context models (RULER, NoLiMa and similar), so how strong the effect is on DeepSeek V4/V4.1 is unknown.

## 6. Context growth: capping and evicting injected memory

### Takeaway
Systems cap memory at injection time (size limits per string or file) and evict later (clearing old tool results, compaction into a summary, writing externally with restorable references). Each eviction rewrites history and so costs one cache write. Anthropic's `clear_at_least` exists to make each invalidation worth paying for.

### Cited Findings
**Anthropic context editing**
- Context editing runs server-side; the client keeps full history.
- `clear_tool_uses_20250919` defaults: trigger at 100k input tokens; keep the last 3 tool uses; cleared results are replaced with a placeholder. Options: `exclude_tools`, `clear_tool_inputs`, `clear_at_least`.
- Clearing "invalidates cached prompt prefixes when content is cleared". `clear_at_least` makes each clear worth the cache write.
- `clear_thinking_20251015` keeps the last N thinking turns.
- Near the threshold, Claude gets a warning to save important information to the memory tool.
- SDK compaction (deprecated) injects a summary prompt as a user turn at 100k and replaces the history with a `<summary>`. Server-side compaction (`compact_20260112`) is recommended instead.
— [Anthropic context editing](https://platform.claude.com/docs/en/build-with-claude/context-editing)

**Anthropic memory tool**
- Pairs memory with compaction: "memory preserves the information that must survive summarization" — [Anthropic memory tool docs](https://platform.claude.com/docs/en/agents-and-tools/tool-use/memory-tool)

**Claude Code**
- `additionalContext` is capped at 10,000 characters per string; overflow goes to a file plus a 2,000-character preview — [Claude Code hooks reference](https://code.claude.com/docs/en/hooks)
- `MEMORY.md` is capped at 200 lines / 25KB. Writes over the limit return an error telling Claude to rewrite the index. CLAUDE.md files over 4 MiB are skipped entirely — [Claude Code memory docs](https://code.claude.com/docs/en/memory)

**Letta**
- Each block has a hard character limit (examples use 5000) — [Letta memory blocks docs](https://docs.letta.com/guides/agents/memory-blocks)

**Manus**
- Compression must be restorable: drop a page's content but keep its URL, drop a document but keep its path. Failed actions stay in context as evidence — [Manus blog](https://manus.im/blog/Context-Engineering-for-AI-Agents-Lessons-from-Building-Manus)

**Anthropic engineering guidance**
- Tool result clearing is the "lightest" form of compaction. Compaction should maximize recall first, then precision. Sub-agents return condensed summaries of about 1,000–2,000 tokens — [Anthropic, Effective context engineering](https://www.anthropic.com/engineering/effective-context-engineering-for-ai-agents)

### Inferences
- For regolith, every delivered memory should carry a stable handle (memory id plus provenance), so a later eviction can replace the body with a restorable stub (Manus style) rather than lose it. Evictions should be batched (a `clear_at_least` analogue) so each prefix invalidation pays for itself. On DeepSeek with tools, eviction must never touch `reasoning_content` of messages still sent back, and the safest unit of eviction is whole old tool results.
- Size caps at delivery time (as Claude Code caps hook text and MEMORY.md) are cheaper than eviction, because they never invalidate the cache.

### Gaps
- I found no DeepSeek-side context-editing or compaction API; eviction on DeepSeek is left to the client.
- I fetched no LangGraph doc on trimming or summarizing message state.
