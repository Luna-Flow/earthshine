# Trigger layer of agent memory recall: when do real systems and research decide to recall?

Research date: 2026-12-04. Scope: the *trigger* (what fires recall, what is matched against what, when), not storage or ranking. Every claim carries a source; unverified items are in Gaps.

## Q1. Task-start recall: what do products load at the start of a session/task?

### Takeaway
Every product surveyed loads a small, always-on instruction/memory set at session start, then defers everything else to a second, narrower trigger (path glob on a touched file, model judgement on a description, or explicit mention). Claude Code is the most explicit about the split: ancestor CLAUDE.md plus the first 200 lines/25KB of MEMORY.md at launch; subdirectory CLAUDE.md and `paths:` rules only when a matching file is touched. Codex is the outlier: one load per run, with no lazy tier.

### Cited Findings

**Claude Code (CLAUDE.md, rules, auto memory)**
- Ancestor files load at launch and subdirectory files load lazily. The docs say "Files in subdirectories load on demand." — [Claude Code memory docs](https://code.claude.com/docs/en/memory)
- Lazy trigger: a subdirectory CLAUDE.md loads "once Claude reads, writes, or edits another file in that subdirectory". A Bash command that counts as a read also triggers it. — [Claude Code memory docs](https://code.claude.com/docs/en/memory)
- AGENTS.md in a subdirectory loads when Claude opens a file there with the Read tool and that directory has no CLAUDE.md of its own. — [Claude Code memory docs](https://code.claude.com/docs/en/memory)
- `.claude/rules/*.md`: a rule without `paths` frontmatter loads at launch. A rule with `paths:` holds glob patterns and loads "only when Claude works with matching files". Globs use bracket-expression syntax, and an invalid pattern matches nothing. — [Claude Code memory docs](https://code.claude.com/docs/en/memory)
- `claudeMdExcludes` globs are matched against absolute file paths. — [Claude Code memory docs](https://code.claude.com/docs/en/memory)
- Auto memory: "the first 200 lines or 25KB of `MEMORY.md`, whichever comes first, load at session start". Topic files are not loaded at startup, and Claude reads them on demand with ordinary file tools. When MEMORY.md nears the limit, the harness reminds Claude to keep one line per entry. When it goes over, the harness returns an error telling Claude to rewrite the index. — [Claude Code memory docs](https://code.claude.com/docs/en/memory)
- Lazily loaded files have a per-file size limit. Over the limit, Claude receives only the head plus a note to Read the rest. This applies since v2.1.309. — [Claude Code memory docs](https://code.claude.com/docs/en/memory)
- After `/compact`, root CLAUDE.md is re-injected from disk. Nested CLAUDE.md and path-scoped rules "load again on demand", that is, only after a matching file is touched again. — [Claude Code memory docs](https://code.claude.com/docs/en/memory)
- The `InstructionsLoaded` hook exposes the load reason as one of `session_start`, `nested_traversal`, `path_glob_match`, `include`, or `compact`. This is effectively the product's own taxonomy of recall triggers. — [Claude Code hooks docs](https://code.claude.com/docs/en/hooks)

**Codex (AGENTS.md)**
- Codex builds the instruction chain once per run (in the TUI, about once per session), with no cache. Global scope is `~/.codex/AGENTS.override.md` or `AGENTS.md`. Project scope walks from the git root down to the cwd and takes at most one file per directory (override, then AGENTS.md, then `project_doc_fallback_filenames`). Files are concatenated root to cwd and capped by `project_doc_max_bytes`, default 32 KiB. — [Codex AGENTS.md docs (now at learn.chatgpt.com)](https://learn.chatgpt.com/docs/agent-configuration/agents-md)

**Cursor rules**
- The four types are Always Apply (`alwaysApply: true`, every chat), Apply Intelligently (the agent reads `description` and decides), Apply to Specific Files (globs matched against paths of files in context, auto-attached), and Apply Manually (@-mention). A rule set to Apply Intelligently with no description "may not be applied". — [Rules docs; cursor.com/docs/context/rules now 308-redirects to docs.grok.com](https://docs.grok.com/build/agents-window/rules)
- Nested AGENTS.md files apply when working in that directory or its children. They combine with parent files, and the more specific one wins. — [same](https://docs.grok.com/build/agents-window/rules)

**Windsurf / Devin Desktop (Cascade)**
- Rules use a `trigger` frontmatter field: `always_on`, `glob` (applies when the agent works with files matching `globs`), `model_decision` (the agent decides from the description), or `manual`. Legacy `.windsurf/rules/` and `.windsurfrules` are imported. AGENTS.md, AGENTS.local.md, and AGENT.md are always-on and read from the root and every directory down to the cwd. Rules are "injected into the agent's context at the start of every session". — [Devin Desktop Cascade docs (docs.windsurf.com redirects here)](https://docs.devin.ai/desktop/cascade/memories)

**GitHub Copilot**
- `.github/copilot-instructions.md` covers the whole repository. `.github/instructions/*.instructions.md` files use `applyTo` globs (comma-separated) matched against "files Copilot is working on". `excludeAgent: "code-review" | "cloud-agent"` turns a file off for one of those surfaces. On GitHub.com, path-specific files are supported only by the cloud agent and code review. With multiple AGENTS.md files, the nearest one in the tree wins. — [GitHub docs: repository instructions](https://docs.github.com/en/copilot/how-tos/configure-custom-instructions/add-repository-instructions)

**Anthropic memory tool (API)**
- When the tool is present, the API auto-adds to the system prompt "ALWAYS VIEW YOUR MEMORY DIRECTORY BEFORE DOING ANYTHING ELSE". Task-start recall is therefore a *prompted deliberate* action (the model calls `view /memories`), not a harness injection. — [Memory tool docs](https://platform.claude.com/docs/en/agents-and-tools/tool-use/memory-tool)

**Letta**
- Memory blocks attached to an agent "are in-context (pinned to the system prompt)", so core memory is always loaded. Older messages stay retrievable through retrieval tools. — [Letta memory docs](https://docs.letta.com/guides/agents/memory)

### Inferences
- The industry converges on three task-start tiers: (1) always-on, small and capped (MEMORY.md at 200 lines/25KB, Codex at 32 KiB); (2) path-glob lazy, fired by the first touch of a file in scope; (3) description-gated, where the model decides from a one-line description (Cursor "Apply Intelligently", Windsurf `model_decision`, Claude Code skills and auto-memory topic files). Regolith's (a) lease-start maps to tier 1, and "file path touched for the first time" maps exactly to tier 2.
- In every product the path-glob trigger fires on file *access* (read/edit/in-context), not on intent. It cannot fire before the agent touches the file, so a memory about a file the agent should have opened but did not is never recalled. Pairing it with tier 3 (an index of descriptions) covers that gap.
- Claude Code's post-compaction behaviour (lazy files must be re-triggered) shows a design hazard: once fired, a trigger is treated as consumed, and the information is lost when context is rewritten. Regolith should define whether a cue "re-arms" after compaction.

### Gaps
- Cline Memory Bank, Mem0 (e.g., any auto-search on add or start), and Zep/Graphiti (context-block retrieval at thread start) were not verified this session. I fetched no primary docs for them, so no mechanism claims are made.
- Letta archival_memory_search / conversation_search tool names and sleep-time agents: the fetched page did not cover them.
- Cursor auto-generated "Memories" and Windsurf auto-generated memories: the fetched pages did not describe their retrieval trigger. Cursor's docs domain now redirects to docs.grok.com. The ownership change behind this is not verified here.

## Q2. Event- and keyword-triggered recall: what exactly is matched?

### Takeaway
Production event triggers are lexical or structural, never semantic. OpenHands matches whole-token, case-insensitive keywords against the *user message only* and path globs against touched files, with per-conversation dedup. Claude Code hooks match on tool name or event subtype (exact string list or unanchored JS regex), and the hook script itself must do any content matching (e.g. "429" in a tool error) and return `additionalContext`. No product found ships a built-in "recall on tool error text" memory feature; it has to be built from a `PostToolUseFailure` hook.

### Cited Findings

**OpenHands (software-agent-sdk; "microagents" are now "skills")**
- There are three trigger classes: `KeywordTrigger` (keywords "appear in the user's query"), `TaskTrigger`, and `PathTrigger` ("activated when the agent touches a file whose path matches" gitignore-style globs). — [trigger.py, OpenHands/software-agent-sdk](https://github.com/OpenHands/software-agent-sdk/blob/main/openhands-sdk/openhands/sdk/skills/trigger.py)
- The keyword match is a whole-token, case-insensitive regex: the keyword is lowercased and the regex is `(?<![a-z0-9])keyword(?![a-z0-9])` against the lowercased message. The keyword `git` therefore does not fire on "github", while `/linear` still fires. — [skill.py `_keyword_matches`](https://github.com/OpenHands/software-agent-sdk/blob/main/openhands-sdk/openhands/sdk/skills/skill.py)
- Path globs are compiled to an anchored regex with `fullmatch`. `**` spans segments, a pattern without a slash matches the basename at any depth, and matching is case-sensitive. — [skill.py `_compile_path_glob`](https://github.com/OpenHands/software-agent-sdk/blob/main/openhands-sdk/openhands/sdk/skills/skill.py)
- Matched text is only the TextContent of the *user message*. Content is appended as a user-message suffix through a template. `skip_skill_names` suppresses skills already injected (dedup). Path rules go through a separate `get_tool_use_suffix(file_path, ...)` with the same dedup. — [agent_context.py](https://github.com/OpenHands/software-agent-sdk/blob/main/openhands-sdk/openhands/sdk/context/agent_context.py)
- Skills without triggers are "always active" in `<REPO_CONTEXT>`. Triggered skills are also listed in `<available_skills>`, so the agent can read them deliberately. Trigger and deliberate paths coexist. — [skill.py docstrings](https://github.com/OpenHands/software-agent-sdk/blob/main/openhands-sdk/openhands/sdk/skills/skill.py)
- The user docs say only that such skills are "only loaded when a prompt includes one of the trigger words". — [OpenHands keyword skills docs](https://docs.openhands.dev/overview/skills/keyword)

**Claude Code hooks**
- Relevant events: `SessionStart` (matcher on start type: `startup|resume|clear|compact|fork`), `UserPromptSubmit` (no matcher, always fires), `PreToolUse`/`PostToolUse`/`PostToolUseFailure` (matcher on tool name), `PostToolBatch`, `SubagentStart`, `InstructionsLoaded`, `CwdChanged`, `FileChanged`, `PreCompact`/`PostCompact`. — [Claude Code hooks docs](https://code.claude.com/docs/en/hooks)
- Matcher semantics: `*`/empty matches everything. A string of only `[A-Za-z0-9_\- ,|]` is an exact name or list, "not a regex". Any other character makes it an unanchored JS RegExp (`Edit.*` also matches `NotebookEdit`). A per-handler `if` uses permission-rule syntax such as `Bash(git *)` or `Edit(*.ts)`. — [Claude Code hooks docs](https://code.claude.com/docs/en/hooks)
- `additionalContext` is wrapped in a system reminder at the firing point. For SessionStart/SubagentStart it goes before the first prompt, for UserPromptSubmit alongside the prompt, and for Pre/PostToolUse(Failure)/PostToolBatch next to the tool result. The cap is 10,000 characters per string. Beyond that, the text is saved to a file and a 2,000-char preview is shown, and Claude is not told to read the file. Docs advise factual phrasing because imperative text "can trigger prompt-injection defenses". On resume, saved text is replayed rather than recomputed. — [Claude Code hooks docs](https://code.claude.com/docs/en/hooks)

### Inferences
- For regolith (b): the established pattern is a cheap lexical prefilter at a well-defined harness point. Use tool name/event type as the coarse matcher, then whole-token keywords or a glob on the payload, then dedup per session. A "429" cue would be a `PostToolUseFailure`-style hook whose script greps the error text. Neither OpenHands nor Claude Code matches cue text against tool *output* natively.
- OpenHands' whole-token rule (`git` ≠ `github`) is a concrete precedent against plain substring matching, which over-fires.
- The research in Q4 (TriggerBench) shows lexical/semantic similarity between trigger and stored constraint is often absent in prospective tasks. This argues for agent-authored cues (what the *future situation* will look like) rather than matching on memory content. Regolith's "agent writes cues" design is aligned with this.

### Gaps
- No product found that recalls memory specifically on tool errors as a built-in feature; this is absence of evidence from the sources read, not proof.
- No measured over-trigger rates for OpenHands keyword skills or Claude Code path rules were found.

## Q3. Deliberate search: memory tools exposed to the model and how often models use them

### Takeaway
Deliberate recall is everywhere (Anthropic `memory` tool, Letta retrieval tools, auto-memory topic files read on demand), but vendors prop it up with a mandatory instruction at task start, which suggests models do not reliably search unprompted. The independent evidence is mostly about *use after recall*. MERIT finds agents ignore roughly half of correct memories already in context, and AMA-Bench reports a secondary graph-search tool invoked in only 10% of cases.

### Cited Findings
- The Anthropic memory tool is client-side with the commands view/create/str_replace/insert/delete/rename. The API auto-injects a protocol telling the model to view memory first and to "ASSUME INTERRUPTION". Docs frame it as "just-in-time context retrieval". — [Memory tool docs](https://platform.claude.com/docs/en/agents-and-tools/tool-use/memory-tool)
- MERIT (Mishra & Mishra, arXiv:2609.05441) ran 23,440 scored episodes. Agents act on a correctly retrieved value only 55% of the time. Ignore Rate is 0.45–0.53 across implementations, and even a clean full-transcript memory ignores up to 0.50 of held facts in multi-fact episodes. Embedding retrieval on updated facts swings between 0.30 and 0.95 across models. Update-on-write stores hold 0.70–1.00. Full replay is never cost-efficient (best condition 2.7–3.9× marginal utility per dollar). Trace causes: stale and fresh values co-occur without provenance, and agents act on the facts nearest the task phrasing. — [arXiv:2609.05441](https://arxiv.org/abs/2609.05441)
- AMA-Bench (arXiv:2602.22769): the graph search tool was invoked in only 10% of a 200-QA sample (via search snippet, not read in full). — [arXiv:2602.22769](https://arxiv.org/pdf/2602.22769)
- Mem2ActBench (arXiv:2601.19935) argues that benchmarks under-test cases where the agent must *infer* that it needs memory from an underspecified request (via search snippet). — [arXiv:2601.19935](https://arxiv.org/html/2601.19935)
- LoCoMo-Conv (Chang & Chen, arXiv:2609.03467) rewrites questions into implicit, counterfactual, and composed first-person styles. Conversational framing "exposes substantial retrieval gaps" for mem0, A-MEM, and others, especially for implicit and composed queries. — [arXiv:2609.03467](https://arxiv.org/html/2609.03467v2)

### Inferences
- The task-start "ALWAYS VIEW" injection is itself evidence that vendors do not trust unprompted deliberate recall at the start of a task. Regolith (a) should be harness-driven, not left to the agent.
- MERIT's result moves the problem: even perfect triggering yields roughly 50% use. Recall presentation (provenance, recency, contradiction marking) is a co-equal design surface with trigger timing. This matches regolith's append-only plus provenance stance.

### Gaps
- No primary-source count of how often models call `archival_memory_search` or the Anthropic memory tool unprompted mid-task was found. The MEMTRACK claim that agents fail to call memory tools came only via a secondary blog and is not used.
- LangMem and Mem0 search-tool usage rates: not found.

## Q4. Research on prospective memory and proactive vs reactive recall

### Takeaway
A 2026 cluster of papers treats "remember to act when X happens" as prospective memory (PM). Results are consistent. PM is much harder than retrospective recall and has a sharp precision/recall trade-off. Embedding retrieval fails because triggers lack lexical or semantic overlap with the stored intention. Always-visible core memory, explicit flagging of intentions at encoding, and LLM-judged staged checks with evidence links beat similarity retrieval.

### Cited Findings
- **PM-Bench** (Liu & Gabriel, UCLA, arXiv:2607.12385, COLM 2026). It is a text "Virtual Week" (after Rendell & Craik 2000): 7 days, 80 steps, 57 event-based and 26 time-based tasks, 74 lures, 11 update events, and 11 hidden state channels the agent must query. The metric is Set-F1. Macro over 8 models: optional (agent-controlled) heartbeat 65.1%, todo-ledger 62.8% (best precision 73.2%, fewest FPs 134), single baseline 60.0%, auto-heartbeat every 60m/30m 56.6%/57.8% (FPs 422/489), hierarchical multi-agent 45.2% despite 1,661 queries. The best hit rate on non-clock channel monitoring is 16.7%. No setup exceeds 50% on cross-day or update tasks. The abstract attributes 65.1% to "a GPT-5.4 agent", but the tables show it as the macro over models (GPT-5.4 alone scores 79.1%), so the abstract looks inconsistent. — [arXiv:2607.12385](https://arxiv.org/html/2607.12385v1). Note: arXiv:2609.37125 cites PM-Bench under a different ID (2602.11541), as reported in a search summary that I did not verify.
- **Pro-Memory** (Bei, Liu, Wei, … Tong, arXiv:2611.05731). An intention is (id, objective, optional activation condition, ONCE/RECURRING, evidence refs). Objectives and conditions are immutable, and evidence is append-only. Evidence linked to pending intentions is protected from recency eviction. Per step: an LLM updates intentions and nominates at most 8. Linked evidence is read. An LLM assesses each as Act/Wait/Observe/Satisfied/Invalidated. The controller validates references structurally. Recall is *not* embedding-based. Ablations: removing evidence links costs 8.45 Set-F1 (Haiku 4.5) and more than doubles false alarms; disabling one-shot retirement raises false alarms; removing maintenance costs about 2 points. Cost is 1.10–1.61M tokens per PM-Bench run, against about 22–26× that for T-Mem (associative triggers). A-Mem and T-Mem over-trigger by treating "memory relevance as evidence the intention was due". Grounding cites Kliegel's four phases, Marsh et al., and Scullin et al. on commission errors (which motivates retirement). — [arXiv:2611.05731](https://arxiv.org/html/2611.05731)
- **TriggerBench** (Zhang, …, Meng, Lu, arXiv:2606.23459). It covers five dimensions, positive/negative/overloaded variants, and matched retrospective controls. Retrospective recall reaches about 98% up to 100K tokens, while PM drops sharply with length. GPT-5.2 (high) scores well on positives but 43.94% on negative controls. GPT-4o scores 82.7% on negatives but has low recall, which the authors call an "always-remind" heuristic. With GPT-4.1, long context (60%) beats RAG (51.62%), Mem0 (53.2%) and A-MEM (41.42%) because "triggers lack lexical and semantic overlap with latent constraints". Letta-style always-visible core memory reaches 62.29%. Explicit delegation at encoding ("give me a heads-up") raises PM accuracy from 57.4% to 100% on the state-tracking positive variant. An overloaded trigger (concurrent request) shifts semantics and further breaks similarity retrieval. It cites Einstein & McDaniel 1990 and McDaniel & Einstein 2000 (multiprocess: strategic vs automatic PM). — [arXiv:2606.23459](https://arxiv.org/abs/2606.23459)
- **BudgetPM** (Di et al., arXiv:2609.37125). It treats "when to check external state for a stored intention" as budget allocation. A logistic gate keeps 99.9–100% of unconstrained quality on PM-Bench with 42–54% fewer observations and beats adapted Mem0/PMA workflows. The design rule: local gating suffices when capacity covers demand, and future-aware scheduling helps under scarcity. — [arXiv:2609.37125](https://arxiv.org/abs/2609.37125)
- **Typed Intention Stores (PIS)** (arXiv:2609.01272). DeepSeek-Chat with PIS reaches 82.9% Set-F1 on PM-Bench, and the paper notes evaluation is concentrated on PM-Bench (search-summary level, not read in full). — [arXiv:2609.01272](https://arxiv.org/abs/2609.01272v1)

### Inferences
- Cue design matters more than the matcher. TriggerBench's explicit-delegation result (57.4% to 100%) is the LLM analogue of implementation intentions: an "if X then Y" plan formed at encoding. It supports regolith having the agent write cues *at write time*, phrased as future situations.
- Similarity retrieval is the wrong trigger for prospective memory (TriggerBench, Pro-Memory). Cheap structural triggers (lease start, event type, path, keyword) plus an LLM "is it due?" check on a small nominated set (Pro-Memory caps it at 8) is the best-supported shape.
- Fixed-period polling (auto-heartbeat) loses to agent-controlled polling and raises FPs 2–3×. Monitoring hidden channels is the weakest point everywhere.
- Retirement and dedup after firing (Pro-Memory one-shot retirement, OpenHands `skip_skill_names`) are measured or explicit defences against commission errors and repeat firing.

### Gaps
- Cognitive-science primary sources (Gollwitzer on implementation intentions, Tulving & Thomson on encoding specificity, McDaniel & Einstein 2000 on the multiprocess framework) were not fetched. Only the secondary citations above (TriggerBench cites McDaniel & Einstein 2000) are confirmed. None of the agent papers read invokes implementation intentions or encoding specificity by name; Pro-Memory explicitly does not.
- TriggerBench's per-dimension tables (Tab. 3, 13, 14) were only partially read.

## Q5. Which trigger designs have measured results, and what failure modes are reported?

### Takeaway
Measured results exist only in research benchmarks (PM-Bench, TriggerBench, MERIT, BudgetPM, Pro-Memory). Product trigger mechanisms (globs, keywords, hooks) have no published effectiveness numbers. Three failure modes recur: over-triggering (always-remind, false alarms from polling and relevance-as-due), missed triggers (low overlap, long context, overloaded turns, unmonitored channels), and recalled-but-unused memory (about 50% ignore rate). Context bloat is handled in products by hard caps rather than measured.

### Cited Findings
- Over-triggering: auto-heartbeat raises FPs from 199 (baseline) to 422–489 [PM-Bench](https://arxiv.org/html/2607.12385v1); an "always-remind" model scores 43.94% on negatives [TriggerBench](https://arxiv.org/abs/2606.23459); relevance is mistaken for due-ness in A-Mem/T-Mem [Pro-Memory](https://arxiv.org/html/2611.05731).
- Missed triggers: non-clock channel hit rate is at most 16.7% [PM-Bench](https://arxiv.org/html/2607.12385v1); PM collapses with context length and overloaded triggers [TriggerBench](https://arxiv.org/abs/2606.23459); Pro-Memory miss rate is still 0.32–0.37 in some settings [Pro-Memory](https://arxiv.org/html/2611.05731).
- Recalled but unused: Ignore Rate is 0.45–0.53 [MERIT](https://arxiv.org/abs/2609.05441).
- Context bloat controls in products: MEMORY.md 200 lines/25KB, subdirectory files truncated with a read-more note, hook output capped at 10k chars with a 2k preview [Claude Code memory](https://code.claude.com/docs/en/memory), [hooks](https://code.claude.com/docs/en/hooks); Codex 32 KiB combined [Codex](https://learn.chatgpt.com/docs/agent-configuration/agents-md). Claude Code docs say longer CLAUDE.md files "reduce adherence" and gives no number [Claude Code memory](https://code.claude.com/docs/en/memory).
- Stale triggers: lazy-loaded instructions vanish after compaction until re-triggered [Claude Code memory](https://code.claude.com/docs/en/memory); hook additionalContext is replayed stale on resume [hooks](https://code.claude.com/docs/en/hooks).

### Inferences
- Evaluate regolith triggers with PM-Bench-style Set-F1 plus explicit negative controls (TriggerBench style). Report FPs separately, since every paper shows recall gains bought with false alarms.
- Because of MERIT, measure "acted on recalled memory" and not just "recalled".

### Gaps
- No ablation was found comparing harness-injected (pushed) recall against agent-invoked (pulled) tool recall on the same task, which is the core regolith (b) vs (c) question. Closest proxies: TriggerBench (always-visible core memory beats RAG) and PM-Bench (agent-controlled heartbeat beats fixed heartbeat).
- No published numbers for over-triggering of glob, keyword, or hook-based recall in any product.
