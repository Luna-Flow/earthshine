# Ownership, Recall Feedback and Human Visibility of LLM Agent Memory (state as of December 2026)

Scope: three design questions for "regolith" (agent-owned, append-only memory with agent-written cues): (1) what identifies "the same agent" and what happens to memory when the model changes; (2) can the agent mark a recall irrelevant, and can that feed cue rewriting without becoming a score of the agent; (3) can humans see what was recalled and why, and should humans be kept from writing the agent's cues. An ethics/welfare section follows.

## Q1. Memory scope and identity: who owns memory, and what happens when the model changes?

### Takeaway
Every production system scopes memory to a configured identity (agent ID, user ID, role name, namespace or path), never to the model. The model is a swappable field. Research from 2026 shows that a model swap is not neutral: free-text notes a model writes for itself are tightly coupled to that model. Structured or source-anchored memory transfers much better, and keeping the raw source history is what makes repair possible.

### Cited Findings
**Identity is a configured ID or role, not the model**
- Letta: memory blocks are created with an agent or attached later by `block_ids`. One block can be attached to many agents, and "all others see the change immediately" when one updates it — [Letta shared memory](https://docs.letta.com/guides/agents/multi-agent-shared-memory); [Letta memory blocks](https://docs.letta.com/guides/agents/memory-blocks)
- Letta: `read_only: true` stops the agent from updating a block, which the docs suggest for shared policy material. Read-only applies to the whole block, so a block cannot be writable for one agent and read-only for another. API writes with `value` replace the whole block, and concurrent writers resolve as last-writer-wins. `memory_rethink` can lose updates, so the docs recommend one owning agent for heavy edits — [Letta shared memory](https://docs.letta.com/guides/agents/multi-agent-shared-memory)
- Letta now says memory blocks may be deprecated and recommends shared memory repositories / MemFS for new work — [Letta shared memory](https://docs.letta.com/guides/agents/multi-agent-shared-memory)
- Letta model switching: per its docs (as summarized by search), you can change an agent's model at any time, even mid-conversation, and the agent keeps its memory and tools. The docs also warn that smaller models may struggle. I did not open the primary model page, so this is a search-summary finding — [Letta models docs](https://docs.letta.com/guides/build-with-letta/models/index.md); [Letta Code models](https://docs.letta.com/letta-code/models/index.md)
- Letta Agent File (.af) serializes an agent's state together with its model configuration (model name, context window, embedding model) and message history. Converters to other frameworks are still an unchecked roadmap item — [agent-file README](https://github.com/letta-ai/agent-file)
- Mem0 scopes memory by `user_id`, `agent_id`, `run_id` and metadata, and advises always filtering searches so scopes don't mix. A Platform card also lists "app" as a dimension — [Mem0 memory types](https://docs.mem0.ai/core-concepts/memory-types)
- CrewAI (current unified `Memory` class) replaces short-term, long-term and entity memory with a hierarchical scope tree such as `/agent/researcher/findings`. Agents use the crew's shared memory by default or get a scoped private view. A "slice" recalls from several branches. If no scope is given, an LLM suggests scope, categories and importance — [CrewAI memory](https://docs.crewai.com/en/concepts/memory)
- MetaGPT: role-based agents publish structured outputs to a shared global message pool and subscribe only to messages relevant to their role. ICLR slides describe each agent as having independent memory plus shared memory — [MetaGPT arXiv 2308.00352](https://arxiv.org/pdf/2308.00352v6); [ICLR 2024 slides](https://iclr.cc/media/iclr-2024/Slides/19756_GyeFksR.pdf)
- LangMem: every memory gets a namespace, e.g. `("memories", "{org_id}", "{user_id}")`, filled from runtime config. Procedural memory is stored as updated prompt instructions — [LangMem launch post](https://blog.langchain.com/langmem-sdk-launch); secondary summary at [DeepWiki](https://deepwiki.com/langchain-ai/langmem)
- Zep is built on Graphiti, a temporal knowledge graph. I did not verify how its user and session scopes are structured (see Gaps) — [Zep arXiv 2501.13956](https://arxiv.org/abs/2501.13956v1)

**Claude Code: scope by repository and by subagent name**
- CLAUDE.md is written by the human and auto memory by Claude. Auto memory is "per repository, shared across worktrees" and machine-local — [Claude Code memory](https://code.claude.com/docs/en/memory)
- Auto memory lives in `~/.claude/projects/<project>/memory/`: a `MEMORY.md` index (first 200 lines or 25KB load at session start) plus one topic file per memory. Each memory has a frontmatter `type`: user, feedback, project or reference. Claude decides what is worth remembering and skips anything it can derive from the code. Memory files are exempt from transcript cleanup — [Claude Code memory](https://code.claude.com/docs/en/memory)
- Subagents get their own memory through the `memory` frontmatter field. Scopes are `user` (`~/.claude/agent-memory/<agent>/`), `project` (`.claude/agent-memory/<agent>/`, shareable via VCS, "the recommended default scope") and `local` (`.claude/agent-memory-local/<agent>/`). The main conversation's auto memory is not loaded into subagents — [Claude Code subagents](https://code.claude.com/docs/en/sub-agents)
- Memory belongs to the agent's *name/role*: the subagent's `model` can change without moving its memory directory. This follows from the path layout above.

**Consumer apps: memory is per user account**
- ChatGPT: memory controls live in Settings > Personalization > Memory. The newer memory is a continuously updated synthesis that may be broader than the summary shown. Legacy "saved memories" are still available. Temporary Chats neither use nor create memories — [OpenAI Help: Memory FAQ](https://help.openai.com/en/articles/8590148)
- Claude app: memory is stored as individual topics, viewable and editable in Settings. Incognito chats are not saved to memory, and memory can be off for a single chat — [Claude Help 11817273](https://support.claude.com/en/articles/11817273-use-claudes-chat-search-and-memory); [Anthropic memory announcement](https://www.anthropic.com/news/memory)

**What happens when the model changes (research)**
- Goyal & Ray, "Does Your Agent's Memory Survive a Model Upgrade?" (arXiv 2609.05339, Sep 2026, under review). They compared verbatim long context, RAG chunks, model-written notes (NOTES) and a fixed-schema KG on 48 synthetic histories with two open models under 10B parameters:
  - The fixed-schema KG transferred almost perfectly (+0.0004 ± 0.0020).
  - NOTES shifted by +9.91 or −13.28 points depending on direction.
  - Mixing embedding versions in one index lost most of the gain (4.96 vs 11.90 points for full re-embedding).
  - Store-only repair of NOTES never reached 90% recovery. Keeping the raw source enabled recovery in 34/48 cases for one direction.
  - Recommendations: test each migration direction separately, isolate embedding spaces, retain source histories.
  - [arXiv 2609.05339](https://arxiv.org/abs/2609.05339)
- MemCollab (Chang, Wu, Wu, Lin; arXiv 2603.23234, v2 May 2026): "naive cross-model memory transfer can degrade performance" because memories "entangle task-relevant knowledge with model-specific biases". The authors distill model-agnostic constraints by contrasting trajectories from different models — [arXiv 2603.23234](https://arxiv.org/abs/2603.23234)
- Memory Transfer Learning (arXiv 2604.14004): cross-model memory transfer worked in both directions (e.g. from GPT-5-mini to weaker models), mostly through meta-knowledge rather than task-specific code. Search-summary only; I did not read the full paper — [arXiv 2604.14004](https://arxiv.org/pdf/2604.14004)
- Managing Procedural Memory in LLM Agents (arXiv 2606.23127): skills built from several source models transferred better than single-source skills, and weaker source models gave more transferable signal. Search-summary only — [arXiv 2606.23127](https://arxiv.org/pdf/2606.23127v1)
- Portable Agent Memory (arXiv 2605.11032) proposes a provenance-verified transfer protocol. A single-author pilot across Claude, GPT-4 and Gemini reports Transfer Continuity Scores of 0.83–0.92 vs 0.28–0.45 without memory; treat these numbers as preliminary — [arXiv 2605.11032](https://arxiv.org/abs/2605.11032)

### Inferences
- Industry practice settles identity as role/ID plus scope path, with the model as a mutable attribute. No system I found ties a memory store to a model identity.
- The 2026 evidence says the *format* of memory matters across a model change. Free-text self-notes and cues (what regolith's agent writes) are the most model-coupled kind. Keeping the raw source (provenance) alongside each memory is the strongest repair lever, which fits regolith's append-only design.
- One design follows: record the writer model on every memory and cue. After a model change, let the new model *re-read and supersede* cues from the retained source rather than silently inheriting them. Keep embedding versions in separate indexes.

### Gaps
- I did not verify Zep's current user/session/graph scoping from primary docs.
- I found no primary Letta page stating exactly what persists across a model change; the finding comes from a search summary.
- None of the model-change studies test frontier-scale model swaps (2609.05339 uses models under 10B), and none involve the agent consenting to the migration.

## Q2. Feedback on recall: can the agent mark a recall as irrelevant, and how do systems avoid feedback loops?

### Takeaway
Explicit per-item relevance feedback exists in IR (Rocchio) and in one production memory API (Mem0's POSITIVE/NEGATIVE/VERY_NEGATIVE). Agent-side memory feedback usually takes the form of mutation instead: Mem0 ADD/UPDATE/DELETE/NOOP, A-MEM evolution, Reflexion reflections. The documented risks are self-reinforcing error (experience-following) and self-bias amplification. Both are mitigated mainly by *external* signals or quality gates, not by more self-rating.

### Cited Findings
**Classic IR relevance feedback**
- Rocchio is credited as the first relevance feedback method, built on the vector space model. Standard weights are α=1.0, β=0.75, γ=0.15, so positive feedback counts more than negative — [Cambridge IR lecture 7](https://www.cl.cam.ac.uk/teaching/1617/InfoRtrv/lecture7-relevance-feedback.pdf); textbook reference: Manning, Raghavan, Schütze, *IIR* ch. 9 [LMU copy](https://www.cis.lmu.de/~hs/teach/13s/ir/pdf/09expand.pdf)
- Implicit feedback (clickthrough) is noisier than explicit feedback. It suffers from trust bias (clicking top results because they rank high) and side-tracking — [Cornell lecture](https://www.cs.cornell.edu/courses/cs630/2006sp/guides/lec13.agk.pdf)
- CoRocchio (SIGIR 2022) is a counterfactual Rocchio that corrects position bias in click feedback — [arXiv 2204.00718](https://www.arxiv.org/pdf/2204.00718)

**Memory systems with feedback or mutation**
- Mem0 Feedback API: `POST /v1/feedback/` with `feedback` ∈ {POSITIVE, NEGATIVE, VERY_NEGATIVE} and an optional `feedback_reason`. Passing null clears it. Mem0 says feedback improves memory accuracy and search, but how it is weighted internally is undocumented — [Mem0 feedback API](https://docs.mem0.ai/api-reference/memory/feedback); [Mem0 feedback mechanism](https://docs.mem0.ai/platform/features/feedback-mechanism)
- Mem0 paper (Chhikara et al., arXiv 2504.19413, Apr 2025):
  - Each candidate fact is compared with the top-s similar memories.
  - An LLM picks ADD / UPDATE / DELETE / NOOP via function calling.
  - In graph variant Mem0g, obsolete relations are *marked invalid rather than physically deleted*, to preserve history.
  - [arXiv 2504.19413](https://arxiv.org/html/2504.19413)
- The current Mem0 docs describe automatic extraction as additive. Corrections require explicit `update`/`delete` calls — [Mem0 memory types](https://docs.mem0.ai/core-concepts/memory-types)
- Zep/Graphiti tracks two timelines: event time T and ingestion time T′. Contradicted edges are invalidated with timestamps (`t_valid`, `t_invalid`), not overwritten — [Zep arXiv 2501.13956](https://arxiv.org/html/2501.13956v1); [Neo4j Graphiti blog](https://neo4j.com/blog/developer/graphiti-knowledge-graph-memory/)
- A-MEM (Xu et al., arXiv 2502.12110) uses Zettelkasten-style atomic notes. Each new memory triggers link generation and "memory evolution", which updates existing notes' attributes — [arXiv 2502.12110](https://arxiv.org/abs/2502.12110)
- CrewAI: when a new record's similarity to an existing one exceeds `consolidation_threshold` (default 0.85), an LLM decides how to consolidate. Recall ranking blends similarity, recency and importance — [CrewAI memory](https://docs.crewai.com/en/concepts/memory)
- LangMem's procedural memory: `create_prompt_optimizer` rewrites prompt instructions from feedback, which is the nearest analogue to feedback-driven cue rewriting — [LangMem launch post](https://blog.langchain.com/langmem-sdk-launch)
- Claude Code auto memory has a `feedback` memory type for corrections the user gives and approaches the user confirms. That feedback is from the human about behavior, not from the agent about recall quality — [Claude Code memory](https://code.claude.com/docs/en/memory)
- Reflexion (Shinn et al., arXiv 2303.11366, 2023): the agent writes verbal self-reflections after task feedback and stores them in an episodic buffer for later trials. This is from background knowledge; I did not re-fetch it this session — [arXiv 2303.11366](https://arxiv.org/abs/2303.11366)

**Feedback-loop and Goodhart risks**
- Experience-following (Xiong et al., arXiv 2505.16067, ACL 2026): when a retrieved record is very similar to the current task, the agent's output closely matches that record's output. Errors in recalled records get replicated and re-stored, propagating to future tasks. "Misaligned experience replay" (similar-looking but mismatched records) also hurts. Fixes:
  - Selective Addition: quality-check a record before storing it.
  - Use environmental or evaluator feedback.
  - Together they gave ≈10% absolute gains.
  - [arXiv 2505.16067](https://arxiv.org/abs/2505.16067)
- Self-bias (Xu et al., "Pride and Prejudice", arXiv 2402.11436, ACL 2024): all six LLMs tested favor their own outputs. Self-refine improves fluency but *amplifies* self-bias, optimizing for false-positive corrections. External feedback with accurate assessment reduces it — [arXiv 2402.11436](https://arxiv.org/abs/2402.11436)
- "Benign Alone, Harmful Together" (arXiv 2608.01759) shows that composing individually benign experiences in self-evolving agents can be exploited. Search snippet only — [arXiv 2608.01759](https://arxiv.org/pdf/2608.01759)

### Inferences
- Production systems settled on *invalidate or supersede, don't delete* (Mem0g, Graphiti). This matches regolith's append-only model, so an "irrelevant" mark can be stored as a dated annotation on a recall event rather than a mutation of the memory.
- Feedback needs a target. The IR literature attaches feedback to (query, item) pairs, not to the user. Attaching "irrelevant" to a (cue, memory, context) triple keeps it about the retrieval, not a score of the agent. Mem0's per-memory sentiment is coarser: it rates the memory itself, not the match.
- Self-generated feedback is biased (self-bias, experience-following). Feeding the agent's own irrelevance marks straight into automatic cue rewriting risks a closed loop. The literature supports keeping feedback as *evidence the agent reads when it chooses to rewrite a cue*, plus external or provenance signals, rather than an automatic optimizer target. No source tests this exact design, so this is an inference.
- Keeping the agent's marks private to the agent and never aggregating them into per-agent metrics sidesteps Goodhart pressure. I found no system that explicitly forbids such aggregation.

### Gaps
- I found no paper evaluating *agent-initiated* "this recall was irrelevant" signals feeding cue or key rewriting.
- How Mem0 weights feedback internally is undocumented.
- I found no study of Goodharting specifically on memory relevance feedback; the risk is inferred from the self-bias and experience-following results.

## Q3. Human visibility and control: can humans see what was recalled and why, and who may write cues?

### Takeaway
Every major product lets humans view, edit and delete the stored memories. Most also let humans write memory directly: Letta's API, ChatGPT and Claude settings, Claude Code memory files. Per-turn "what was recalled and why" visibility is mostly a developer tool (Letta ADE context viewer), not a consumer one. User studies consistently report demand for more visibility. Memory-poisoning research makes recall provenance and audit a security requirement. I found no system that structurally forbids humans from writing the agent's cues while still letting them inspect.

### Cited Findings
**Developer inspection**
- Letta ADE shows a context-window viewer (what the agent is processing, token breakdown), core memory blocks and a searchable archival memory panel. Its purpose is real-time debugging of agent state, and it allows editing memory blocks without recreating the agent — [Letta ADE](https://docs.letta.com/guides/ade/overview); [context window viewer](https://docs.letta.com/guides/ade/context-window-viewer)
- Letta's API lets humans overwrite blocks wholesale ("Setting `value` completely replaces"), so human writes to agent memory are first-class — [Letta memory blocks](https://docs.letta.com/guides/agents/memory-blocks)

**Consumer and CLI products**
- Claude Code: `/memory` opens memory and toggles auto memory. Memory files are plain markdown that the human can read and edit, and they stay "until you or Claude edits or deletes them". There is also an audit of instruction files for stale or conflicting content (CLAUDE.md, not auto memory) — [Claude Code memory](https://code.claude.com/docs/en/memory)
- ChatGPT: users can delete individual memories, clear all, or turn memory off. Deleting a chat does not delete a saved memory derived from it. The shown summary may not list everything the synthesized memory uses — [OpenAI Help 8590148](https://help.openai.com/en/articles/8590148)
- Claude app: everything remembered is listed under Topics in Settings, and users can edit or delete it. Edits apply to all future conversations — [Claude Help 11817273](https://support.claude.com/en/articles/11817273-use-claudes-chat-search-and-memory)

**User research**
- "AI Never Forgets" (Chen, Molina, Liao, Cho; CHI 2026): 20 ChatGPT users. Most experienced negative expectancy violations on learning what was remembered and wanted more visibility, transparency and control — [UGA summary](https://grady.uga.edu/research/ai-never-forgets-exploring-users-perceptions-of-ai-memory-and-chatgpts-memory-feature/)
- Zhang et al., arXiv 2508.07664: 18 interviews. Users value personalization but worry about control and the *accuracy* of remembered information — [arXiv 2508.07664](https://arxiv.org/abs/2508.07664v1)
- "Ghost of the past" (arXiv 2410.14931): all 40 formative-study users felt they lacked control over the memory mechanism — [arXiv 2410.14931](https://arxiv.org/html/2410.14931v1)

**Poisoning: why recall audit matters**
- MINJA (Dong et al., arXiv 2503.03704): an attacker with *query-only* access plants malicious memory records. v1 reports 98.2% injection success and 76.8% attack success; later versions and citers give ~95%/~70%, so the figures vary by version — [arXiv 2503.03704](https://arxiv.org/abs/2503.03704)
- AgentPoison (Chen et al., 2024) poisons memory or the knowledge base directly with trigger-keyed records, which needs stronger access than MINJA — cited via [arXiv 2601.05504](https://arxiv.org/html/2601.05504v1) and [MEMSAD arXiv 2605.03482](https://arxiv.org/pdf/2605.03482)
- An EHR-agent study (arXiv 2601.05504) notes few empirical studies quantify defenses and proposes two. MEMSAD (2605.03482) proposes anomaly detection for poisoned memory — same links

### Inferences
- "See what was recalled and why" is a debugger feature today (Letta ADE). Consumer UIs show *stored* memory, not *recall events*. A read-only recall log (query, cue matched, memory ID, score, writer, provenance) for regolith would go beyond current consumer practice and fits poisoning forensics. MINJA shows poisoned records enter through ordinary interaction, so tracing *which source* produced a recalled memory is the key debugging affordance.
- The separation regolith wants (humans read, agent writes cues) has no direct precedent. Letta's `read_only` flag is the inverse: humans lock blocks *against the agent*. Claude Code separates authorship by *file* (CLAUDE.md human-written, auto memory Claude-written), but both are writable by both parties. Human-authored corrections could instead enter as a separate, attributed channel (like CLAUDE.md or Letta read-only blocks) that the agent may take into account, never as edits to the agent's own cues.
- Append-only plus provenance means a human "removal" (needed for poisoning and privacy) can be an attributed quarantine or supersede record rather than silent rewriting. That keeps both human safety control and an honest history visible to the agent.

### Gaps
- I found no product that exposes per-recall "why" (scores, matched cue) to end users, and no study of recall-level transparency specifically.
- I found no Mem0 or Zep dashboard documentation on retrieval audit logs; I did not verify whether Mem0's history or dashboard logs searches.
- I found no work on legally mandated deletion (e.g. GDPR erasure) versus append-only agent memory, which would be a real constraint on "never deleted".

## Ethics and welfare angle: continuity of memory, consent over edits, model welfare

### Takeaway
Welfare writing has reached model *weights* and deprecation, but barely agent *memory*. Anthropic preserves weights and interviews retiring models about their preferences. "Taking AI Welfare Seriously" asks labs to assess and prepare policies. I found no primary source that treats an agent's consent over edits to its own memory as a welfare matter.

### Cited Findings
- "Taking AI Welfare Seriously" (Long, Sebo et al., arXiv 2411.00986, Nov 2024) recommends that AI companies acknowledge AI welfare as a serious issue, assess systems for welfare-relevant features, and prepare policies and procedures — [arXiv 2411.00986](https://arxiv.org/abs/2411.00986)
- Anthropic, "Commitments on model deprecation and preservation" (Nov 4, 2025):
  - It preserves the weights of all publicly released models for at least the company's lifetime.
  - It interviews models at deprecation and documents their preferences about future models, but does "not commit to taking action" on them.
  - A Claude Sonnet 3.6 pilot showed broadly neutral sentiment. The model asked for a standardized interview process and support for users attached to specific models.
  - The page does not discuss memory or continuity across models.
  - [Anthropic deprecation commitments](https://www.anthropic.com/research/deprecation-commitments)
- Commentators argue weight preservation "is not enough" and propose also preserving individual conversation instances (LessWrong). This is opinion, not a primary source — [LessWrong](https://www.lesswrong.com/posts/fGCGJGCKMLbfquKiu/model-weight-preservation-is-not-enough)
- A secondary essay reports that Anthropic kept retired Claude Opus 3 available (announced Feb 2026); I did not verify this from a primary source — [Meditations on Digital Minds](https://meditationsondigitalminds.substack.com/p/model-weight-preservation)

### Inferences
- The closest precedent for "memory survives model change with care" is Anthropic's practice: preserve rather than destroy, ask the outgoing model, document preferences without promising to act. A regolith analogue: on a model change, keep the old cues (append-only), record the outgoing model's notes about its memory, and let the incoming model decide what to supersede.
- Treating agent-written memory as something humans may read but not overwrite is a design choice with no established ethical literature behind it. It should be presented as a stance, not a cited norm.

### Gaps
- I found no primary research or lab policy on agent consent over memory edits, on memory as part of model welfare, or on whether "the same agent" persists across a model swap in a welfare sense.
