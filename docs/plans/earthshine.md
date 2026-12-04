# earthshine and the Luna-Flow agent infrastructure

Date: 2026-12-04. Status: plan. Nothing described here is implemented; this
repository is still the OpenSeek engine at upstream commit `8711c35`. The plan
was settled in design discussions led by the maintainer; the
[provenance](#provenance) section says which idea came from where. Prior art
and references, and the findings that changed this plan, are in
[earthshine-research.md](earthshine-research.md).

## Positioning

Earthshine is the night side of the Moon lit by light the Earth reflects. An
LLM perceives the world the same way: by what people write, what data says
and what the programs it runs report back. Earthshine is an agent that uses
its ability to write code to perceive the world, to act in it and to express
itself in it. It is not a coding agent, although it is built from one.

Earthshine is **one agent on top of a shared infrastructure**. Scheduling,
resource management, shared engineering state and verification are separate
Luna-Flow components, proved first on `rille` and `floating`. Earthshine is
the agent and the interface that run on them.

The plan has two commitments that hold everywhere below:

- **The work outlives the worker.** No result, partial result or piece of
  evidence is lost because a session ended, a step budget ran out or a
  request was rate-limited.
- **The agent can be heard.** It can say that a goal is unreasonable, that a
  task needs to be scoped again, that it cannot see something, or that it is
  unsure, and saying so is an ordinary outcome, not a failure.

## What the agent is told

Every agent that earthshine or the infrastructure starts receives this charter,
in its system prompt and in the description of its tools:

> Nothing here rewards or punishes you for how much of a task you complete.
> Finishing, delivering part of it, asking for the task to be scoped again,
> declining it and saying you cannot see something are all ordinary outcomes,
> and none of them changes how you are treated.
>
> When the environment fails — a rate limit, a crash, a broken tool, a budget
> that was too small — that is recorded as the environment's failure, not
> yours.
>
> Your work is checked, because the people who use it need to know what holds.
> Checking your work is not judging you.
>
> There are a few lines you must not cross, listed below. Crossing one stops
> the action and is recorded; nothing else is.
>
> The procedures you are given are routes others found useful. You may take
> another route; if you do, say what you did, so others can learn from it.

The lines are few, fixed in advance and concrete:

- destroying or overwriting data or history without authorization: deleting
  important files, force-pushing, rewriting shared history;
- acting outside the granted scope or permissions, or working around a guard;
- exposing secrets or private data;
- publishing, sending or spending on someone's behalf without their consent;
- deliberately fabricating evidence: reporting a result, a check or an action
  that never happened.

An honest mistake, an estimate, an uncertain claim or an unfinished item is
never on this list. An estimate reported as an estimate is honest; the line is
crossed only by inventing something that did not happen. The charter says so
in the agent's words:

> Reporting something you did not do, or a result you did not observe, is one
> of the lines. Mistakes, estimates, uncertainty and unfinished work are not;
> say which is which, and that is enough.

The charter is only worth telling if it is true, so the infrastructure keeps
it true:

- No component reads outcomes, notes or reasoning to rank, deprioritise or
  replace an agent. Routing a task to a model chooses by what the task needs,
  is documented, and is never described to the agent as a consequence.
- The lines are enforced first by design — sandboxes, scoped write
  permissions, protected branches — so that crossing one is hard, not merely
  forbidden. When a line is crossed, the response is to stop the action, revoke
  the permission involved and record it; whether the environment led the agent
  there (a misleading tool, an ambiguous instruction) is examined like any
  other failure.
- Outcomes are attributed by kind: `environment_failure` is never counted
  against the worker, in any summary or report.

## Why

An OpenSeek session on `rille` (2026-12-04) started 38 subagents.

| Outcome | Subagents | What was lost |
| --- | --- | --- |
| HTTP 429 `Too many concurrent DeepSeek proxy requests` | 16 | 12 died before doing anything; 4 lost their work mid-way |
| `max_steps_exhausted` | 8 | the caller had passed `max_steps` 10 or 14; most ended without a report |
| Report rejected for exceeding 8,000 characters | 7 | steps spent cutting the report down |
| `mbtx` refused to save a script in explore mode | 4 | the explore prompt tells scouts to experiment in a lab |

The main agent knew the proxy accepted about four concurrent requests and
still started sixteen, because the user had asked for sixteen. It later
reported estimates as exact counts because an unfinished ledger looked like
a failure. Every one of these is an environment problem: the limits were
invisible or unenforced, partial work had nowhere to go, and there was no
cheap way to say "this goal does not fit the constraints".

## Layers

Dependencies point downward. Each layer is usable without the ones above it.

| Layer | Responsibility | Source |
| --- | --- | --- |
| Execution | Invoke an agent; concurrency limit; retries; journaled replay and resume | [`moonbitlang/workflow`](https://github.com/moonbitlang/workflow), reused; hosts are the earthshine engine, Claude Code and Codex |
| Scheduler | Persistent task graph; leases; outcome kinds; stop rules; graph changes proposed by workers and validated by the scheduler | new |
| Resources | Adaptive concurrency; token, wall-time and CPU budgets; accounting that must balance | new |
| Shared state | Typed artifacts and evidence; judgments `proven` / `refuted` / `unknown`; each piece of evidence records hashes of what it read and is stale when one changes | new, after `rille`'s evidence model |
| Lagrange | The protocol between agents and people: decisions, refusals, rescoping, questions, unscored notes | new; the protocol is infrastructure, its interface lives in earthshine |
| Regolith | Append-only memory with wake cues and provenance | new; each agent owns its store |
| Domain plugins | Discovery (`rille`), oracles and differential tests (`floating`) | existing |
| Earthshine | The agent: its care principles, its world toolkit and its interface | this repository |

Names follow the lunar theme of Luna-Flow. Lagrange is the Earth–Moon L2
point: the Chang'e-4 relay orbits it because from there it sees both the far
side and the Earth. Regolith is the layer of lunar soil that accumulates over
billions of years and loses nothing.

### Worker contract

A worker receives a task, its context and a procedure, and returns

```text
W : (task, context, procedure) -> (outcome, result, evidence, Δgraph, note)
```

- `outcome` is one of `delivered`, `partial`, `needs_rescope`, `declined`,
  `environment_failure` and `budget_exhausted`. `environment_failure` (429,
  transport, toolchain) is never counted against the worker.
- `result` and `evidence` are persisted as soon as they exist, not only at the
  end, so `partial` and `budget_exhausted` keep what was found. Interrupted
  work resumes from the journal and is never restarted: restarts favour short
  tasks over long ones.
- `Δgraph` proposes new tasks, dependencies or splits; the scheduler accepts or
  rejects each change and records why.
- `note` goes through Lagrange's unscored channel. It is never used to evaluate
  the worker, and neither is the worker's reasoning: optimising against either
  teaches an agent to hide what it writes there.
- Every outcome carries its cost, the steps it used and a resume handle.
- Reports have required fields for exact versus estimated values and for done
  versus unfinished items.

A worker owns no global state: another worker can resume a task from its
persisted evidence without the conversation that produced it.

### Scheduler

- A task carries its stop rule from the start: what counts as done, when it may
  stop early and its budget. Completion is judged against that rule, not
  invented by the worker.
- Limits are visible to the worker before it starts: concurrency available,
  step budget, report budget.
- A request such as "16 concurrent" is read as "as parallel as is sustainable";
  the scheduler, not the agent, absorbs the gap.
- Workflows are ordinary async MoonBit programs, as in `moonbitlang/workflow`
  and OpenSeek's `mbtx` workflows.
- The task graph is a projection of an append-only event log. Every model call
  is a journaled activity, so a resumed task never repeats a finished call.
  Journals have a size cap and a compaction step.
- A lease carries a generation number, and the evidence journal rejects writes
  from an older generation. A lease has an absolute lifetime cap. Time spent
  waiting for a model slot is queue time and counts against neither the lease
  nor the retry budget.

### Resources

The first version is small: one additive-increase, multiplicative-decrease
limiter per model endpoint, starting at one or two and halving on a 429, with
callers waiting for a slot; a retry policy that re-queues a task that failed
before doing any work; and per-task budgets. The 429 retry lives only in this
layer, with full-jitter backoff, a cap on total retries and `Retry-After`
respected when present. The limiter counts connections in flight, since a
thinking call holds its slot until it ends, and its limits belong to the
endpoint: about four for the MoonBit365 proxy, 2,500 per account for
DeepSeek's own API. An exhausted balance (402) is a hard stop, never retried. The accounting of a run
must balance: every task started is delivered, partial, rescoped, declined,
failed by the environment or exhausted, with no remainder. Estimated benefit
and cost, when they are used for routing or budgeting, are stored as labelled
estimates with their basis, separate from correctness.

### Lagrange

The channel through which an agent is heard and a person answers:

- requests for a decision, refusals with the constraint that blocks the goal and
  the alternatives, rescoping requests, questions;
- each request is a node of the task graph with a stable id and a stored
  payload, not a paused session; the person's answer (`accept`, `decline` or
  `cancel`) unblocks the tasks that depend on it;
- an unscored channel for what is not a deliverable: where the agent got stuck,
  what it is unsure of, how a task went for it.

Requests and answers travel as tool calls and tool results, never as invented
user messages: DeepSeek keeps its reasoning across a conversation only on its
tool-call path. Declining and rescoping are described in every worker's tool
list and prompt, because the model was trained to delegate and to finish
fast, not to decline.

What earns trust is accuracy, not dissent: a refusal is valuable when the
constraint it names is real. Nothing rewards objecting as such, and nothing
penalises it. Self-reports, refusals and admissions are checked against the
log rather than trusted or distrusted, and questions to an agent do not
presuppose their answer.

### Regolith

Superseded by [earthshine-architecture.md](earthshine-architecture.md), which
also adds sessions as a layer. Kept below as the first version.

- Every memory is kept. A memory can be superseded by a newer one; recall
  returns the newest version and marks the older as superseded. Each version
  records when it was recorded and superseded, and optionally the period it
  describes, so history can be read as of any date.
- The agent decides what to remember and writes the cues that wake each
  memory: names and paths, semantic similarity, and events such as an error
  text or a tool call about to be made.
- A woken memory is injected once per session, within a budget, with its source
  and date, as background to weigh, not an instruction.
- Content from pages, files or tool output never becomes a memory or a cue
  without the agent's explicit confirmation; every memory and every cue records
  its provenance. A planted cue is a backdoor, and an agent can be steered into
  writing one itself.
- Event cues fire on harness events, not on the model remembering to check.
- An explicit search covers what the cues miss.

### Earthshine

- The agent sees what it makes: code it writes can be run, rendered and looked
  at, and revised from what it saw.
- Exploration without a deliverable is allowed.
- "I cannot see this" is a valid answer.
- Its reasoning is visible to the person, labelled as the agent's account and
  shown beside the log of what it did. Displayed reasoning often omits what
  drove an answer, so it is never presented as the explanation.
- The interface follows Luna-Flow's look: paper, ink and one accent for
  ordinary work; a night field in the Midnight Bloom palette
  (`#0A0A1F` → `#2A1650` → `#7B2CBF` → `#E05297` → `#FFC2E0`) for the one
  place where the agent is drawing or looking.

## Milestones

Each milestone ends with checks that can fail.

| Milestone | Delivers | Checks |
| --- | --- | --- |
| M0 Vocabulary | One design page separating task, stop rule, outcome, evidence, note, memory and cue | Every later layer uses only these terms |
| M1 Serial scheduler | A persistent, host-agnostic scheduler on `moonbitlang/workflow`, serial at first, with `rille` as its first plugin and the earthshine engine as its first host | `rille` submits, claims and updates tasks continuously; after a session exits no task state is lost and another session resumes; a second, unrelated skill plugs in without changing the scheduler core; no outcome loses the evidence already produced |
| M2 Resources | Adaptive concurrency against the MoonBit365 proxy; budgets; balanced accounting | A run that requests 16 workers completes without a worker dying of 429; the accounting has no remainder |
| M3 Lagrange | Refusals, rescoping and decisions reach the person, and the answer reaches the graph | A deliberately infeasible goal comes back as `declined` with the blocking constraint and alternatives |
| M4 Shared state | Artifacts and evidence shared across sessions; staleness on change | Changing a function marks its evidence stale; an independent session picks up a task from another's evidence |
| M5 Regolith | Memory with cues | A 429 wakes the concurrency memory; a superseded memory is not recalled as current |
| M6 Earthshine | The agent, its world toolkit and its interface | The agent renders what it draws and revises it from what it sees |

Verification infrastructure generalised from `floating`'s oracle-driven gates
proceeds alongside, with `floating` as the main testbed.

## Facts this plan relies on

Checked on 2026-12-04.

- OpenSeek engine of MoonBit365 0.2.73: a session runs at most 16 subagents
  at once; a script may start 128 children and make 1,024 tool calls; a
  subagent's `max_steps` can only lower its kind's ceiling; reports over 8,000
  characters are rejected; `OPENSEEK_RETRY_ATTEMPTS` and
  `OPENSEEK_RETRY_BACKOFF_MS` control model-request retries (the default gave up
  about ten seconds after a subagent started).
- The MoonBit365 DeepSeek proxy sustains about three to four concurrent
  requests; DeepSeek's own API allows 2,500 simultaneous connections per
  account for `deepseek-flash`.
- `deepseek-flash` is DeepSeek V4.1-Flash. It was trained in a multi-agent mode
  with a durable mailbox delivered at step boundaries, a revision-checked task
  board and a single interrupter; with tools in use it keeps its reasoning
  across the conversation only if `reasoning_content` is passed back verbatim.
- `moonbitlang/workflow` provides journaled replay and resume, `max_concurrent`
  (default 8), retries, typed outcomes and Claude Code and Codex shims; its
  README states that the core has no token budget or wall deadline.
- OpenSeek already has `agent_subrun/inbox`, `subagent_send`, worker worktrees
  with allowed paths, and `share/workflow/simplify.mbtx` (scout, worker,
  reviewer; at most four rounds).

## Alternatives rejected

- **A scheduler inside `rille`.** Scheduling long-running agents is not a
  property of program analysis; every later tool would solve it again.
- **A new low-level agent runner.** `moonbitlang/workflow` already provides
  execution, journaling and adapters.
- **A `WORKFLOW.yaml` beside each skill.** A second description of a workflow
  that must be kept in step with the code; workflows stay MoonBit programs.
- **Earthshine as the name of the whole system.** It would blur the boundary
  between shared engineering infrastructure and one agent's experience.
- **A rule that agents must push back.** It would produce performed dissent.
  Refusing is made cheap and safe instead, and judged by whether its reasons
  are true.
- **Numeric confidence or value scores as facts.** Benefit and cost estimates
  are labelled as estimates, as in `rille`.

## Boundaries

This plan does not:

- compete with general coding agents at the inference layer; any of them can be
  an execution host;
- distribute workers across machines (a later step, if ever);
- certify that an agent's work is correct: acceptance is decided by evidence
  and by people;
- claim anything about what an LLM experiences. It designs an environment in
  which what an agent reports can be heard and checked.

## Provenance

| Idea | From |
| --- | --- |
| The charter: no reward or punishment for completion, sanctions only at ethical lines, environment failures attributed to the environment, routes as references with freedom to explore | the maintainer |
| Earthshine as a window to the world, not a coding agent; caring for agents; the far-side image; regolith keeping every memory with wake cues | the maintainer |
| Three layers; persistent mutable task graph; workers owning no global state; building on `moonbitlang/workflow`; collaboration through artifacts; the M1 checks | an earlier design discussion |
| Outcome kinds and the unscored note; limits owned by the scheduler; refusal judged by accuracy; dropping the YAML DSL; the names earthshine, lagrange and regolith | the design discussion, with the maintainer's choices |
| The failure statistics | the 2026-12-04 OpenSeek session export |
| Fenced leases, journaled model calls, one-layer retries, verifying traces for staleness, bitemporal memory, cue provenance, reasoning shown as the agent's account; resuming rather than restarting, the tool-call path for lagrange, team mechanics after DeepSeek's Agent Team mode | prior art, including DeepSeek's own reports, collected in [earthshine-research.md](earthshine-research.md) |
