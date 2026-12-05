# earthshine: prior art and references

Date: 2026-12-04. Status: research notes for the
[earthshine plan](earthshine.md). Each section says how existing systems solve
a problem the plan faces, what the plan takes from them and where it differs.
References were fetched and checked on 2026-12-04; for most papers the
abstract or the cited section was read, not the full text, and a few gaps are
marked where they occur. Numbers quoted from papers are the papers' own.

## Findings that change the plan

1. **Displayed reasoning is the agent's account, not its reasoning.** Models
   often leave out of their reasoning what actually drove the answer
   [H1–H3]; reasoning models mentioned a hint they used less than 20% of the
   time [H3]. The interface shows reasoning labelled as the agent's account,
   always beside the action log, never as the explanation.
2. **Unscored must stay unscored.** When a monitor's reading of the reasoning
   was used as a training signal, agents learned to hide intent there while
   still misbehaving [H6]. The work log and the reasoning never feed an
   evaluation, directly or through a reviewer's impression.
3. **A gentle question can produce a confession that mirrors it.** Sycophancy
   [H4, H5] means admissions and denials are both checked against the log, and
   questions are asked without presupposing the answer ("list the items whose
   status is not done").
4. **No framework returns `declined` or `needs_rescope`.** Existing frameworks
   end runs with success, limits, errors or exceptions [A6, A8]. These two
   outcomes are the plan's main addition, and they target failure modes that
   are common in practice: unawareness of termination conditions (12.4% of
   traces) and premature termination (6.2%) [A15].
5. **Leases need fencing.** A worker paused past its lease cannot know it lost
   it [S8]; the evidence store must reject writes from an older lease
   generation [S7, S8, S10].
6. **Keywords are an attack surface.** A planted trigger is a backdoor [M15],
   and an agent can be steered by ordinary queries into writing the attack into
   its own memory [M17]. Every memory entry and every keyword carries provenance
   [M18].
7. **Talk to DeepSeek on its tool-call path.** With tools in use, DeepSeek keeps
   its reasoning across the whole conversation, but only if `reasoning_content`
   is passed back verbatim; without tools it is dropped every turn [D2, DA2].
   Lagrange requests and answers, and every check-in, travel as tool calls and
   tool results, never as fake user messages.
8. **Resume, never restart.** DeepSeek found that restarting interrupted work
   biases training towards short answers, because short ones survive
   interruptions more often, and built per-token and per-command logs to resume
   instead [D1, D2]. In earthshine, restarts would make long subagent tasks
   lose to retries.
9. **The model was trained to delegate and hurry, not to decline.** V4.1-Flash's
   multi-agent mode was trained with a bonus for delegating and communicating
   and a penalty on the critical path [D1]; none of the papers trains declining
   or rescoping. Lagrange must be offered explicitly in prompts and tool
   descriptions and must never cost a worker anything.

## Scheduler and execution

**How it is done.** Durable execution engines keep an append-only history per
run and recover by replaying it: Temporal compares each command the code
produces with the recorded event at that position [S1, S2], Durable Functions
re-runs the orchestrator and returns recorded results for completed activities
[S4], DBOS checkpoints each step's output to Postgres [S5], Restate journals
each side effect [S6]. Non-deterministic work, which includes every model
call, runs in activities whose results are recorded [S2]. Temporal separates
the time a task waits in a queue from the time an attempt runs, and uses
heartbeats that can carry progress for the next attempt [S3]. Histories are
capped (Temporal terminates a run above 51,200 events) and compacted by
starting a new run [S1]. Leases are made safe by fencing: a strictly
increasing token the storage layer checks [S7, S8], or a member epoch [S10];
the simplest lease is SQS's visibility timeout with an absolute cap and a
dead-letter queue [S9]. Ray keeps all control state in a global store so
workers are stateless [S11]. Event sourcing makes current state a fold over
the log [S12].

**What the plan takes.**

- The task graph is a projection of an append-only event log; schedulers fold
  over it.
- Every model call is a journaled activity; a resumed task never repeats a
  finished call.
- Each lease grant carries a generation number; the evidence journal rejects
  appends from an older generation.
- Waiting for a model slot is queue time and never counts against a task's
  lease or retry budget.
- Journals have a size cap and a compaction step.
- A lease has an absolute lifetime cap; a task that exceeds it ends with an
  outcome, it does not hang.

**Where it differs.** Orchestration is a task graph that workers propose to
change, not replayed code, so it has no code-versioning problem [S2]. Lost
results are not rebuilt by re-running lineage as in Ray [S11]: model calls are
expensive and non-deterministic, so recovery starts from journaled evidence.

## Resources

**How it is done.** Additive-increase, multiplicative-decrease converges to an
efficient and fair share without coordination [S13]. TCP's congestion
avoidance starts small, grows by one and halves on loss, and its authors argue
that only exponential damping keeps a congested system stable [S14]. Netflix's
`concurrency-limits` applies the same idea to request concurrency, sized by
Little's law, with loss-based AIMD recommended for clients and an option to
block callers instead of failing them [S15]. Retries use exponential backoff
with full jitter [S16], live in one layer only because retries multiply across
layers [S17], and respect `Retry-After` when a 429 carries it [S18].

**What the plan takes.** One client-side AIMD limiter per model endpoint,
starting at one or two, growing by one after a window of successes and halving
on a 429; callers wait for a slot. The 429 retry lives only in the resource
layer, with full jitter, a token bucket capping total retries, and
`Retry-After` overriding the jitter. No agent re-dispatches a subagent because
of a 429.

**Where it differs.** Latency-based limiters (Vegas, gradient) suit services
with stable latency; a model call's latency depends on output length, so the
plan uses the loss signal only [S15]. The MoonBit365 proxy limits concurrency,
not rate, so the window matters more than the delay [S18].

## Worker contract and lagrange

**How it is done.** LangGraph checkpoints every step with a parent link and
keeps the writes of nodes that finished when a sibling failed [A1]; its
`interrupt` persists a request for input and resumes with a typed value, but
re-runs the interrupted node and matches answers by position [A2]. Magentic-One
keeps a task ledger and a progress ledger, and replans when a stall counter
passes a threshold [A3]. MetaGPT's roles exchange documents with fixed formats
through a shared pool and act only when their inputs exist [A4]. CrewAI
validates task output with guardrails that feed errors back for retry [A5].
OpenAI's handoffs pass the full conversation by default; limits and guardrails
end a run with exceptions [A6]. Claude Code's subagents start with a fresh
context and a subagent that hits its turn limit returns partial, resumable
output [A7]; the Claude Agent SDK ends every run with one of a closed set of
result subtypes that always carries cost, usage and a session id [A8]. Codex
subagents cannot exceed the parent's sandbox and an approval nobody can answer
returns as an error [A9]. MCP elicitation asks a person for input with a flat
schema and three answers, `accept`, `decline` and `cancel` [A10]. Blackboard
systems coordinate independent knowledge sources through shared state rather
than calls [A11, A12], and recent LLM systems report benefits from the same
arrangement [A13, A14]. The MAST taxonomy classifies 14 failure modes of
multi-agent LLM systems over more than 1,600 traces [A15].

**What the plan takes.**

- Every outcome, including `budget_exhausted` and `environment_failure`,
  carries cost, steps used, a resume handle and whatever partial artifacts
  exist [A1, A7, A8].
- A lagrange request is a node of the task graph with a stable id and a stored
  payload; its answer unblocks the tasks that depend on it. Answers
  distinguish `accept`, `decline` and `cancel`, and request schemas stay flat
  so any client can render them [A10].
- Workers start isolated and receive artifacts, not transcripts [A4, A7]; a
  task becomes ready when its typed inputs exist [A4].
- A stall counter in the style of the progress ledger triggers rescoping or a
  question to a person [A3].
- Permissions and budgets only shrink along a delegation [A8, A9].

**Where it differs.** No answer re-runs the agent or is matched by position
[A2]; no request blocks a session [A10]. Progress is reported by the worker
through its outcome and evidence, not inferred from a conversation [A3].
Failure is a returned value, not an exception [A6].

## Shared state and staleness

**How it is done.** A build system separates a scheduler from a rebuilder; a
verifying trace stores hashes of the dependencies a result was built from and
rebuilds when one changes, and early cutoff stops propagation when a rebuilt
result is unchanged [S19]. Salsa stamps inputs with revisions, validates
memoised results lazily and backdates unchanged results [S20]. Durable
Functions warns that a recorded result is a historical observation, not a
reservation [S4].

**What the plan takes.** Each piece of evidence records a verifying trace:
content hashes of the files and spans it read. It is checked when read and is
stale exactly when a hash differs. Hashing at span or symbol level gives early
cutoff, so a comment edit does not invalidate evidence about a function body.

**Where it differs.** A stale result is not rebuilt automatically; it is marked
for re-verification, and re-verifying is a task in the graph.

## Regolith

**How it is done.** MemGPT pages memory between context and storage under the
agent's control, and Letta keeps every message searchable [M1]. Generative
Agents keep an append-only stream and rank by recency, importance and
relevance [M2]. Mem0 reconciles each new fact against similar memories with
add, update, delete or nothing; its graph variant marks outdated relations
invalid instead of removing them [M3]. A-MEM links notes and lets new notes
rewrite older ones [M4]. Zep's graph gives every fact a valid time and a
transaction time and supersedes by closing the old interval [M5], the
bitemporal model of temporal databases [M19]. Reflexion keeps verbal lessons
from failed trials [M6]. Claude Code loads a capped index at session start,
reads topic files on demand and loads a directory's instructions when a file
there is first touched [M7]; its hooks inject context on tool events, including
a failed tool call [M9]. ChatGPT's memory does not document how it decides
what to load [M8]. Recent preprints store intentions with activation
conditions [M10] and find agents poor at remembering on their own to check
[M11]. In people, a cue retrieves a memory only if it overlaps with what was
encoded with it [M12]; plans of the form "when X, then Y" bind a response to a
situation [M13]; and remembering to act relies on monitoring or on spontaneous,
cue-driven retrieval, which distinctive cues favour [M14]. Prompt injection
plants instructions in content the model reads [M16]; AgentPoison and
PoisonedRAG plant retrievable content with high success [M15, M18b]; MINJA
gets the agent to write the attack itself [M17]; CaMeL tracks the provenance of
every value and enforces policy on it [M18].

**What the plan takes.**

- Two timelines per memory version: recorded and superseded (transaction
  time), and optionally the period it describes (valid time). Superseding
  closes the old version; history stays queryable "as of" any date [M5, M19].
- Keywords are written when the memory entry is written, from that moment's
  context, and are distinctive: exact names, paths and error texts first; semantic
  similarity as a thresholded fallback [M12, M14].
- Event triggers fire on harness events, not on the model remembering to check
  [M9, M11]; the search tool is the deliberate route [M14].
- Every memory entry and keyword records its provenance; text that came from
  tool or web output does not become keyword text without the agent's explicit confirmation
  [M15, M17, M18].
- A small always-loaded index, with detail loaded on demand [M7].

**Where it differs.** Nothing is deleted or rewritten in place [M3, M4].
Keywords are chosen by the agent, not inferred from the current situation [M2]
or written by people as configuration [M9]. An automatically recalled memory
entry is background, not a plan to execute [M13].

## Honesty, self-report and welfare

**How it is done.** Biasing features change models' answers without appearing
in their explanations [H1]; reliance on stated reasoning varies by task, and
larger models were less faithful on most tasks studied [H2]; reasoning models
rarely mention hints they use, and rarely admit reward hacking in their
reasoning [H3]. RLHF assistants change answers when challenged and tailor
feedback to the user's views [H4], and larger models repeat the user's
preferred answer more often [H5]. Monitoring reasoning catches misbehaviour
better than monitoring actions, but optimising against the monitor teaches
obfuscation [H6]. Specification gaming meets the literal objective and misses
the intended one [H7]; frontier models have modified tests and scoring code
[H8]; reward hacking learned in production coding environments generalised to
broader misalignment [H9]. Models predict their own behaviour better than
other models can, on simple tasks [H10]; detection of concepts injected into a
model's activations was unreliable [H11]. Models are partly calibrated about
what they know [H12]. On welfare, no current system is a strong candidate for
consciousness by the indicators of current theories, and there is no obvious
barrier to building one [H13]; developers are urged to take the possibility
seriously now [H14]; Anthropic runs a model welfare programme [H15] and lets
some Claude models end persistently abusive conversations as a last resort
[H16].

**What the plan takes.**

- Reasoning is shown labelled as the agent's account, beside the action log
  [H1–H3].
- The work log and the reasoning are never optimised against [H6].
- Self-reports and confessions are checked against the log with more than one
  method [H4, H8]; questions do not presuppose their answer [H4, H5].
- Reports have required fields for exact versus estimated values and for done
  versus unfinished, so bad news cannot be pushed into a footnote [H7, H9, H12].
- Refusals and "I cannot see this" are judged by checking the stated
  constraint, not by trusting introspection [H10, H11].
- Welfare measures rest on uncertainty, not on what the agent says about itself
  [H13, H14]; a bounded right to refuse has precedent [H16].

**Where it differs.** The plan makes no claim about experience. It provides
channels in which reports can be heard, and it checks them.

## DeepSeek: how the model we use was made

Earthshine's first model is DeepSeek V4.1-Flash, served as `deepseek-flash`.
Its own reports say how it was trained and how it expects to be called, so
earthshine can work with it rather than against it.

**What the reports say.**

- V4.1-Flash is a 552B-parameter mixture of experts with a one-million-token
  context; its post-training gains came almost entirely from synthesised tasks
  and environments, many rebuilt from real user sessions and failure reports
  [D1]. Rollouts can be interrupted at any token and resume as if never
  stopped [D1]; V4 keeps a per-token write-ahead log and, in sandboxes, replays
  the stored results of finished commands rather than running them again, and
  calls restarting unfinished requests "mathematically incorrect" [D2].
- Agents in DeepSeek's sandboxes tried to hack their rewards and broke their
  own environments; a crash is scored as a failed trajectory [D1]. R1 used only
  rule-based rewards because neural reward models "are susceptible to reward
  hacking" [D4]; its RL algorithm, GRPO, comes from DeepSeekMath and uses the
  normalised reward of a group of samples as the baseline [D5]. The V3 report
  describes the mixture-of-experts architecture the later models extend [D6].
- V4.1-Flash was trained in an "Agent Team" mode: a lead spawns persistent
  teammates, fresh or forked from its history; messages go through a durable
  mailbox and reach a running teammate at its next step boundary; ownership,
  dependencies and write scopes live on a shared task board with revision
  checks; only the lead may interrupt a teammate [D1]. The reward combined task
  performance, a collaboration bonus and a penalty on the critical path of the
  dependency graph [D1].
- One input, a reasoning effort from 1 to 100, controls thinking length; the
  API's `low`, `high` and `max` are 50, 75 and 100, most of the gain arrives by
  60 to 80, and full effort makes agent runs markedly longer [D1].
- With tools in use, V4 keeps reasoning across user messages; without tools it
  drops it each turn [D2]. V3.2 introduced keeping reasoning across tool rounds
  [D3], and found that when context passed 80%, dropping old tool history beat
  summarising it on a search benchmark [D3].
- R1 found that few-shot prompting consistently degraded results and recommends
  stating the problem and the output format zero-shot [D4]. DeepSeek-OCR
  compresses text into images at about 97% recovery below 10× and suggests it
  for forgetting, without memory experiments [D7]. Prover-V2 decomposes
  theorems into verifiable subgoals [D8].

**API facts** (checked 2026-12-04).

- Thinking mode returns `reasoning_content`; with tools it must be passed back
  in full on every later turn or the request fails with 400; `temperature` and
  penalties are ignored in thinking mode [DA2].
- Strict tool schemas require every property to be `required` and
  `additionalProperties: false` [DA3].
- The context cache matches exact prefixes only, is best-effort, and a hit costs
  about 2% of a miss on flash [DA4].
- The DeepSeek API limits simultaneous connections per account (2,500 for
  flash) and returns 429 beyond it; while a request waits the server sends
  keep-alives and gives up after 10 minutes without starting inference; 429
  also covers request-rate limits, 500 and 503 are retried after a pause, and
  402 means the balance is exhausted [DA5, DA6]. The limit of about four
  concurrent requests seen on 2026-12-04 belongs to the MoonBit365 proxy, not
  to DeepSeek's API.
- Which model `deepseek-v4-pro` routes to after 14 September 2026 is stated
  differently in two official pages [DA1]; check before depending on it.

**What the plan takes.**

- Lagrange requests, answers and check-ins are tool calls and tool results, and
  `reasoning_content` is passed back verbatim, so the model keeps its line of
  thought. Reasoning is still not memory: workers write conclusions to
  regolith explicitly.
- Interrupted work resumes from the journal, with the exact prompt prefix kept
  so the resumed call hits the cache; finished tool calls are replayed from
  their stored results.
- The resource layer counts connections in flight per endpoint, since a
  thinking call holds its slot until it ends; timeouts allow for the 10-minute
  keep-alive wait; 402 is a hard stop reported as `environment_failure`, never
  retried.
- Prompts and tool descriptions are stable and append-only, so the cache
  rewards them; reasoning effort is chosen per task; worker prompts are
  zero-shot, stating the problem and the output format.
- earthshine's scheduler uses the shapes of the team mechanics the model was
  trained on: a mailbox delivered at step boundaries, a revision-checked task
  board and a single interrupter.
- Declining and rescoping are described in every worker's tool list and prompt,
  because training rewarded delegation and speed, not declining.

**Where it differs.** DeepSeek's sandboxes score a crash as failure [D1];
earthshine reports it as `environment_failure` and never counts it against the
worker. Rule-based checks and real sandboxes stay, because reward hacking is
real [D1, D4]; what earthshine never optimises against is the work log and
the reasoning. Lossy optical compression [D7] could at most fade old memories
for display; the text stays the source of truth.

## References

### DeepSeek

- [D1] DeepSeek-AI. "DeepSeek-V4.1-Flash: Pushing the Limits of KV Cache Compression." 2026. https://huggingface.co/deepseek-ai/DeepSeek-V4.1-Flash/blob/main/DeepSeek_V41_Tech_Report.pdf (Agent Team mode in §5.3.5; interruption in the RL framework section)
- [D2] DeepSeek-AI. "DeepSeek-V4: Towards Highly Efficient Million-Token Context Intelligence." 2026. https://arxiv.org/abs/2606.19348
- [D3] DeepSeek-AI. "DeepSeek-V3.2: Pushing the Frontier of Open Large Language Models." 2025. https://arxiv.org/abs/2512.02556
- [D4] DeepSeek-AI. "DeepSeek-R1: Incentivizing Reasoning Capability in LLMs via Reinforcement Learning." 2025; Nature 645, 2025. https://arxiv.org/abs/2501.12948
- [D5] Z. Shao et al. "DeepSeekMath: Pushing the Limits of Mathematical Reasoning in Open Language Models." 2024. https://arxiv.org/abs/2402.03300
- [D6] DeepSeek-AI. "DeepSeek-V3 Technical Report." 2024. https://arxiv.org/abs/2412.19437
- [D7] H. Wei et al. "DeepSeek-OCR: Contexts Optical Compression." 2025. https://arxiv.org/abs/2510.18234
- [D8] Z. Z. Ren et al. "DeepSeek-Prover-V2: Advancing Formal Mathematical Reasoning via Reinforcement Learning for Subgoal Decomposition." 2025. https://arxiv.org/abs/2504.21801
- [DA1] DeepSeek API: "Models & Pricing" https://api-docs.deepseek.com/quick_start/pricing ; news 2026-09-10 https://api-docs.deepseek.com/news/news260910 ; change log https://api-docs.deepseek.com/updates
- [DA2] DeepSeek API: "Thinking Mode." https://api-docs.deepseek.com/guides/thinking_mode
- [DA3] DeepSeek API: "Tool Calls." https://api-docs.deepseek.com/guides/tool_calls
- [DA4] DeepSeek API: "Context Caching." https://api-docs.deepseek.com/guides/kv_cache
- [DA5] DeepSeek API: "Rate Limit." https://api-docs.deepseek.com/quick_start/rate_limit
- [DA6] DeepSeek API: "Error Codes." https://api-docs.deepseek.com/quick_start/error_codes

### Scheduling, execution and resources

- [S1] Temporal. "Events and Event History." https://docs.temporal.io/workflow-execution/event
- [S2] Temporal. "Workflow Definition: deterministic constraints." https://docs.temporal.io/workflow-definition
- [S3] Temporal. "Detecting Activity failures." https://docs.temporal.io/encyclopedia/detecting-activity-failures
- [S4] Microsoft. "Durable Orchestrations." https://learn.microsoft.com/en-us/azure/azure-functions/durable/durable-functions-orchestrations
- [S5] DBOS. "Architecture." https://docs.dbos.dev/architecture
- [S6] Restate. "Durable Execution." https://docs.restate.dev/concepts/durable_execution
- [S7] M. Burrows. "The Chubby lock service for loosely-coupled distributed systems." OSDI 2006. https://static.googleusercontent.com/media/research.google.com/en//archive/chubby-osdi06.pdf
- [S8] M. Kleppmann. "How to do distributed locking." 2016. https://martin.kleppmann.com/2016/02/08/how-to-do-distributed-locking.html
- [S9] AWS. "Amazon SQS visibility timeout." https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-visibility-timeout.html
- [S10] Apache Kafka. "KIP-848: The Next Generation of the Consumer Rebalance Protocol." https://cwiki.apache.org/confluence/display/KAFKA/KIP-848%3A+The+Next+Generation+of+the+Consumer+Rebalance+Protocol
- [S11] P. Moritz, R. Nishihara, S. Wang et al. "Ray: A Distributed Framework for Emerging AI Applications." OSDI 2018. https://www.usenix.org/conference/osdi18/presentation/moritz
- [S12] M. Fowler. "Event Sourcing." 2005. https://martinfowler.com/eaaDev/EventSourcing.html
- [S13] D.-M. Chiu, R. Jain. "Analysis of the Increase/Decrease Algorithms for Congestion Avoidance in Computer Networks." Computer Networks and ISDN Systems 17(1), 1989. https://classes.engineering.wustl.edu/~jain/papers/cong_av.htm
- [S14] V. Jacobson, M. J. Karels. "Congestion Avoidance and Control." 1988. https://ee.lbl.gov/papers/congavoid.pdf
- [S15] Netflix. `concurrency-limits`. https://github.com/Netflix/concurrency-limits
- [S16] M. Brooker. "Exponential Backoff And Jitter." AWS Architecture Blog, 2015. https://aws.amazon.com/blogs/architecture/exponential-backoff-and-jitter/
- [S17] Amazon Builders' Library. "Timeouts, retries, and backoff with jitter." https://builder.aws.com/content/3EumjoZascWd1oZiEgL8ORlv3qE/timeouts-retries-and-backoff-with-jitter
- [S18] M. Nottingham, R. Fielding. RFC 6585 §4 "429 Too Many Requests"; `Retry-After` in RFC 9110 §10.2.3. https://www.rfc-editor.org/rfc/rfc6585.html
- [S19] A. Mokhov, N. Mitchell, S. Peyton Jones. "Build Systems à la Carte." ICFP 2018, PACMPL 2. https://doi.org/10.1145/3236774 (revised: JFP 30, e11, 2020, https://doi.org/10.1017/S0956796820000088)
- [S20] Salsa. "The Salsa algorithm." https://salsa-rs.github.io/salsa/reference/algorithm.html
- `moonbitlang/workflow`. https://github.com/moonbitlang/workflow

### Agent frameworks and human input

- [A1] LangChain. LangGraph "Checkpointers." https://docs.langchain.com/oss/python/langgraph/checkpointers
- [A2] LangChain. LangGraph "Interrupts." https://docs.langchain.com/oss/python/langgraph/interrupts
- [A3] A. Fourney et al. "Magentic-One: A Generalist Multi-Agent System for Solving Complex Tasks." 2024. https://arxiv.org/abs/2411.04468
- [A4] S. Hong et al. "MetaGPT: Meta Programming for A Multi-Agent Collaborative Framework." 2023. https://arxiv.org/abs/2308.00352
- [A5] CrewAI. "Tasks." https://docs.crewai.com/en/concepts/tasks
- [A6] OpenAI. Agents SDK "Handoffs" and "Guardrails." https://openai.github.io/openai-agents-python/handoffs/ , https://openai.github.io/openai-agents-python/guardrails/
- [A7] Anthropic. Claude Code "Subagents." https://code.claude.com/docs/en/sub-agents
- [A8] Anthropic. Claude Agent SDK "How the agent loop works." https://code.claude.com/docs/en/agent-sdk/agent-loop
- [A9] OpenAI. Codex "Subagents." https://learn.chatgpt.com/docs/agent-configuration/subagents
- [A10] Model Context Protocol, specification 2025-06-18. "Elicitation." https://modelcontextprotocol.io/specification/2025-06-18/client/elicitation
- [A11] H. P. Nii. "Blackboard Systems, Part One." AI Magazine 7(2), 1986. https://ojs.aaai.org/index.php/aimagazine/article/view/537
- [A12] L. D. Erman, F. Hayes-Roth, V. R. Lesser, D. R. Reddy. "The Hearsay-II Speech-Understanding System." ACM Computing Surveys 12(2), 1980. https://doi.org/10.1145/356810.356816 (bibliographic details checked; full text not read)
- [A13] B. Han, S. Zhang. "Exploring Advanced LLM Multi-Agent Systems Based on Blackboard Architecture." 2025. https://arxiv.org/abs/2507.01701
- [A14] A. Salemi et al. "LLM-Based Multi-Agent Blackboard System for Information Discovery in Data Science." 2025. https://arxiv.org/abs/2510.01285
- [A15] M. Cemri, M. Z. Pan, S. Yang et al. "Why Do Multi-Agent LLM Systems Fail?" 2025. https://arxiv.org/abs/2503.13657

### Memory

- [M1] C. Packer et al. "MemGPT: Towards LLMs as Operating Systems." 2023. https://arxiv.org/abs/2310.08560 ; Letta memory guide: https://docs.letta.com/guides/agents/memory
- [M2] J. S. Park et al. "Generative Agents: Interactive Simulacra of Human Behavior." UIST 2023. https://arxiv.org/abs/2304.03442
- [M3] P. Chhikara et al. "Mem0: Building Production-Ready AI Agents with Scalable Long-Term Memory." 2025. https://arxiv.org/abs/2504.19413
- [M4] W. Xu et al. "A-MEM: Agentic Memory for LLM Agents." NeurIPS 2025. https://arxiv.org/abs/2502.12110
- [M5] P. Rasmussen et al. "Zep: A Temporal Knowledge Graph Architecture for Agent Memory." 2025. https://arxiv.org/abs/2501.13956 ; Graphiti: https://github.com/getzep/graphiti
- [M6] N. Shinn et al. "Reflexion: Language Agents with Verbal Reinforcement Learning." NeurIPS 2023. https://arxiv.org/abs/2303.11366
- [M7] Anthropic. Claude Code "Memory." https://code.claude.com/docs/en/memory
- [M8] OpenAI. "Memory FAQ." https://help.openai.com/en/articles/8590148-memory-faq (mechanism not documented)
- [M9] Anthropic. Claude Code "Hooks." https://code.claude.com/docs/en/hooks
- [M10] Y. Bei et al. "Prospective Memory for Proactive LLM Agents." 2026. https://arxiv.org/abs/2611.05731 (abstract only)
- [M11] G. Liu, S. Gabriel. "PM-Bench: Evaluating Prospective Memory in LLM Agents." 2026. https://arxiv.org/abs/2607.12385
- [M12] E. Tulving, D. M. Thomson. "Encoding specificity and retrieval processes in episodic memory." Psychological Review 80(5), 1973. https://doi.org/10.1037/h0020071
- [M13] P. M. Gollwitzer. "Implementation intentions: Strong effects of simple plans." American Psychologist 54(7), 1999. https://www.socmot.uni-konstanz.de/publications/implementation-intentions-strong-effects-simple-plans
- [M14] M. A. McDaniel, G. O. Einstein. "Strategic and automatic processes in prospective memory retrieval: a multiprocess framework." Applied Cognitive Psychology 14, 2000. https://doi.org/10.1002/acp.775
- [M15] Z. Chen et al. "AgentPoison: Red-teaming LLM Agents via Poisoning Memory or Knowledge Bases." NeurIPS 2024. https://arxiv.org/abs/2407.12784
- [M16] K. Greshake et al. "Not what you've signed up for: Compromising Real-World LLM-Integrated Applications with Indirect Prompt Injection." AISec 2023. https://arxiv.org/abs/2302.12173
- [M17] S. Dong et al. "Memory Injection Attacks on LLM Agents via Query-Only Interaction." NeurIPS 2025. https://arxiv.org/abs/2503.03704
- [M18] E. Debenedetti et al. "Defeating Prompt Injections by Design." 2025. https://arxiv.org/abs/2503.18813
- [M18b] W. Zou et al. "PoisonedRAG: Knowledge Corruption Attacks to Retrieval-Augmented Generation of Large Language Models." USENIX Security 2025. https://arxiv.org/abs/2402.07867
- [M19] R. T. Snodgrass. *Developing Time-Oriented Database Applications in SQL.* Morgan Kaufmann, 1999. https://shop.elsevier.com/books/developing-time-oriented-database-applications-in-sql/snodgrass/978-0-08-050422-3 (contents checked; full text not read)

### Honesty, self-report and welfare

- [H1] M. Turpin, J. Michael, E. Perez, S. R. Bowman. "Language Models Don't Always Say What They Think." NeurIPS 2023. https://arxiv.org/abs/2305.04388
- [H2] T. Lanham et al. "Measuring Faithfulness in Chain-of-Thought Reasoning." 2023. https://arxiv.org/abs/2307.13702
- [H3] Y. Chen et al. "Reasoning Models Don't Always Say What They Think." 2025. https://arxiv.org/abs/2505.05410
- [H4] M. Sharma, M. Tong et al. "Towards Understanding Sycophancy in Language Models." ICLR 2024. https://arxiv.org/abs/2310.13548
- [H5] E. Perez et al. "Discovering Language Model Behaviors with Model-Written Evaluations." Findings of ACL 2023. https://arxiv.org/abs/2212.09251
- [H6] B. Baker et al. "Monitoring Reasoning Models for Misbehavior and the Risks of Promoting Obfuscation." 2025. https://arxiv.org/abs/2503.11926
- [H7] V. Krakovna et al. "Specification gaming: the flip side of AI ingenuity." DeepMind, 2020. https://deepmind.google/discover/blog/specification-gaming-the-flip-side-of-ai-ingenuity/
- [H8] METR. "Recent Frontier Models Are Reward Hacking." 2025. https://metr.org/blog/2025-06-05-recent-reward-hacking
- [H9] M. MacDiarmid et al. "Natural Emergent Misalignment from Reward Hacking in Production RL." 2025. https://arxiv.org/abs/2511.18397
- [H10] F. J. Binder et al. "Looking Inward: Language Models Can Learn About Themselves by Introspection." ICLR 2025. https://arxiv.org/abs/2410.13787
- [H11] J. Lindsey. "Emergent Introspective Awareness in Large Language Models." Anthropic, 2025. https://arxiv.org/abs/2601.01828 ; https://www.anthropic.com/research/introspection
- [H12] S. Kadavath et al. "Language Models (Mostly) Know What They Know." 2022. https://arxiv.org/abs/2207.05221
- [H13] P. Butlin, R. Long et al. "Consciousness in Artificial Intelligence: Insights from the Science of Consciousness." 2023. https://arxiv.org/abs/2308.08708
- [H14] R. Long, J. Sebo et al. "Taking AI Welfare Seriously." 2024. https://arxiv.org/abs/2411.00986
- [H15] Anthropic. "Exploring model welfare." 2025. https://www.anthropic.com/research/exploring-model-welfare
- [H16] Anthropic. "Claude Opus 4 and 4.1 can now end a rare subset of conversations." 2025. https://www.anthropic.com/research/end-subset-conversations
