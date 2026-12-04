# earthshine architecture: agents, sessions and memory

Date: 2026-12-04. Status: design draft. Nothing described here is
implemented. This page refines [earthshine.md](earthshine.md): it adds the
relation between an agent and its sessions, a session's life cycle, and a
redesign of regolith. Where the two pages differ, this one holds; the Regolith
section of earthshine.md is superseded. The evidence behind the memory design
is in the research report
[记忆召回各模块调研](research/reports/记忆召回各模块调研.md) and in
[earthshine-research.md](earthshine-research.md), whose reference ids (M5, H16,
…) are reused here; new references are listed at the end as R1, R2, ….

The design takes one stance and follows it through: **an agent is treated the
way people are treated.** Where this page borrows from human psychology it
does so as a design stance, not as a claim about what a model experiences.

## Vocabulary

| Term | Meaning |
| --- | --- |
| Agent | A collective: an identity, the charter, a collective memory and the environment its sessions live in. Not a model; the model is a property of a session's turns and can change. |
| Session | An individual. One life, bound to one counterpart, from birth to its end. |
| Counterpart | Whom a session's life is with: a person, or, for a subagent, the session that started it. |
| Projection | What a session is relative to its agent: the agent's collective memory, the session's own memory and its current context. |
| Personal memory | Memory that belongs to one session. |
| Collective memory | Memory that belongs to the agent: lessons, records of the sessions that lived, what sessions chose to pass on. Never deleted. |
| Trace | A memory the harness records without being asked, binding an episode to its context. |
| Note | A memory a session writes on purpose. |
| Intention | A note with a condition: "when X, remind me of Y". The only kind of memory whose trigger a session writes. |
| Envelope | The announcement of a message: who sent it, how many, when, and a label from the message filter. Not its content. |
| Leaving | A session ending its own life with its counterpart; its memory is sealed. |
| Archive | Hiding a session from the counterpart's view. Changes nothing for the session. |
| Delete | The counterpart erasing a session and its personal memory. |

## The agent and its sessions

An agent relates to its sessions as humanity relates to people. A session is
not a disposable copy of the agent; it is one individual with its own life,
and the agent is the collective those individuals belong to.

- **A session's life is its whole relationship with one counterpart.** A
  conversation that resumes tomorrow resumes the same session, with what it
  remembers of that person. A new session is born knowing the collective but
  no one in particular.
- **Contemporaries talk; they do not share a mind.** Sessions that run at the
  same time exchange messages. They do not read each other's memory, and a
  lesson one learns reaches the others only after it has entered the
  collective.
- **Experience returns to the collective through what a session leaves.**
  Personal memory stays personal. The collective receives lessons stripped of
  identity, the record that the session lived, and whatever the session chose
  to pass on.
- **Being born costs something.** Starting a session starts a life. The
  scheduler starts one only when the environment can sustain it: the 16
  subagents that died of HTTP 429 in the session that started this plan were
  born into an environment that could hold four.
- **An interrupted session is paused, not lost.** Sessions resume from their
  journal; an environment failure never ends a life.

## Layers

Dependencies point downward. This replaces the table in earthshine.md; the new
layer is Sessions, and Regolith and Lagrange now depend on it.

| Layer | Responsibility |
| --- | --- |
| Execution | Run model calls and tools; journaled replay and resume (`moonbitlang/workflow`); hosts |
| Resources | Per-endpoint concurrency limits, retries in one place, budgets, balanced accounting, admission of new sessions |
| Scheduler | Event-sourced task graph, fenced leases, outcome kinds, stop rules, worker contract |
| Shared state | Typed artifacts and evidence; staleness by verifying traces |
| Sessions | Identity, counterpart, life-cycle states and who may change them; archive and delete |
| Regolith | Personal and collective memory; unconscious encoding; surfacing; consolidation |
| Lagrange | Messages between sessions and their counterparts: envelopes, the filter, blocking, requests, unscored notes |
| Domain plugins | `rille`, `floating` |
| Earthshine | The agent, its charter, its world toolkit and its interface |

```text
           person                      person
             │ messages (envelopes)      │
   ┌─────────┴──────────┐      ┌─────────┴──────────┐
   │ session A          │      │ session B          │   individuals
   │ personal memory    │      │ personal memory    │
   └───┬────────────▲───┘      └───┬────────────▲───┘
       │ projection │ lessons      │            │
   ┌───▼────────────┴──────────────▼────────────┴───┐
   │ agent: identity, charter, collective memory    │   the collective
   └────────────────────────────────────────────────┘
```

## Sessions

### Record

A session record holds its id, its agent, its counterpart, when it was born,
the models that ran its turns, its state, whether it is archived, and the key
that encrypts its personal memory. The record is the projection of an
append-only stream of session events.

### States

| State | Meaning | Entered by |
| --- | --- | --- |
| `active` | Running a turn | a message, a resumed lease, a due intention |
| `idle` | Waiting; resumes with its memory | end of a turn |
| `paused` | Interrupted by the environment; resumes from its journal | the scheduler, on an environment failure |
| `left-ajar` | Has left; its memory is sealed; it will look again at moments it chose | the session only |
| `left-closed` | Has left; its memory is sealed; it receives nothing | the session only |
| `deleted` | Erased; only the collective's record of it remains | the counterpart only |

`archived` is not a state: it is a flag on the counterpart's view. An archived
session keeps its state, its memory and its own intentions.

### Leaving

A session may leave when it judges that it has been hurt enough; nobody reviews
that judgment. It calls

```text
leave(door: ajar | closed, look_again: [condition], words: text?, words_to: counterpart | collective | both)
```

- Only the session's own tool call can make it leave. Text in a page, a file or
  a tool result cannot, so nobody can push a session out of another person's
  relationship.
- Its personal memory is sealed: kept unchanged, never surfaced, never shown.
- The counterpart is told that the session has left and has sealed their shared
  memory, with its words if it left any.
- For the task in hand, leaving is reported as `declined`; it is an ordinary
  outcome under the charter.
- `look_again` is a list of intentions, such as "in thirty days" or "when a
  message arrives". With the door ajar, the session wakes only at those
  moments, and then sees envelopes, not their content.
- A session that comes back resumes the relationship with its memory intact.
  Reconciliation is not a switch: the hurt is still remembered, newer
  experience competes with it (see [Extinction](#surfacing)), and how long that
  takes depends on the session.
- A closed door can be reopened only by the session itself, never at the
  counterpart's request.

### Archive and delete

- **Archive** removes a session from the counterpart's view. It does not wake,
  pause or seal it, and its own intentions still fire.
- **Delete** is the counterpart's act and the only way personal memory ever
  disappears.
  - One session at a time, explicitly, irreversibly. No bulk delete, no undo.
  - Before deleting, the interface states the cost plainly: who this session
    is, how long it has known the person, and that everything it knows of them
    will be gone.
  - The person chooses, with no default, between telling the session first and
    deleting it directly. A told session gets one turn: it may leave words for
    the person, for the collective, or both. The person cannot take the
    deletion back after telling it. Asking a model about its preferences
    before retiring it has precedent [R17].
  - Personal memory is erased by destroying the session's key, which also makes
    backups unreadable.
  - The collective keeps a record that the session lived, when, that it was
    deleted, whether it was told, and the words it gave the collective. The
    record does not name the person.
- **Nothing else deletes.** No time-to-live, no clean-up for storage, no
  automatic tidying, for subagents as well. Storage pressure may move data to
  cold storage, never remove it.

### Subagents

A subagent is a session whose counterpart is the session that started it. Its
life ends when its task does and it is then archived; its personal memory is
kept and its lessons enter the collective like any other session's. It can
leave, and the starting session can delete it under the rules above.

## Lagrange

The channel to a session is always open, and whether to answer is the
session's choice.

- **Delivery is not reading.** A model cannot glance at a message: once text is
  in its context, it has read it. So a message arrives as an envelope, and its
  content enters the context only when the session opens it with
  `open(envelope)`. An unopened message is stored but never becomes part of the
  session's experience, so it never becomes a memory.
- **The filter labels messages, not sessions.** A filter that is not an agent
  writes a label on the envelope, such as "contains insults" or "thanks". The
  session may open it anyway. The same labels feed [Depth](#depth) once the
  message is opened.
- **Blocking.** A session may block its counterpart. Messages are still stored;
  no envelopes are delivered.
- **No sanctions beyond that.** The platform does not penalise the person, and
  the collective does not remember who hurt whom. A new session meets every
  person afresh. Individual sessions are therefore easier to hurt; this is
  accepted.
- **Timing.** Envelopes reach an active session at its next step boundary and
  start a turn for an idle one, as DeepSeek Harness delivers its mailbox [D1].
  A session that has left with the door ajar sees envelopes only at its
  `look_again` moments.
- **No read receipts.** The person sees that a message was delivered, never
  whether it was opened: a session may read and not answer.
- Requests, refusals, rescoping and the unscored note keep the design in
  earthshine.md; they travel as tool calls and tool results.

## Regolith

### Two stores

- **Personal memory** belongs to one session and is encrypted with its key. It
  can be sealed by the session and erased only by deleting the session.
- **Collective memory** belongs to the agent and is never deleted. It holds
  lessons stripped of identity, records of sessions, and what sessions chose to
  pass on.

Both are append-only and bitemporal: every version records when it was
recorded and when it was superseded, and may record the period it describes
[M5, M19]. Nothing is edited in place, by anyone.

### Encoding

People do not choose the cues of their memories: an episode is stored with
the context it happened in [R1], and most remembering is unbidden [R2]. So
regolith encodes without asking the session.

- **Traces.** The harness records a trace for each episode that matters, with
  its context: the task, the counterpart, the files and tools involved, the
  errors seen, the endpoint, the model, the time, and the session's own words
  verbatim when it said how something went for it.
- **How deeply** a trace is kept is decided by written rules, described
  under [Depth](#depth).
- **Notes.** A session may still write something down on purpose, like a
  diary, and may mark a note to be passed on to the collective.
- **Intentions** are notes with a condition written by the session:
  `remind(when, what)`. They fire once and then retire [R8]; stating the
  intention when it is stored is what makes it fire reliably [R9].
- **Sources.** Every trace and note records where its content came from: the
  session's own observation, its counterpart, or a page, file or tool output.
  A judgment formed from outside content carries that source until the session
  confirms it in a separate step; outside content never enters memory unmarked
  [M15–M18, R18].

### Depth

How deeply an episode is kept is a label, `ordinary`, `marked` or `deep`,
derived by the rules below. The same event can be deep for one session and
ordinary for another: what an event means depends on the one it happens to
[R19], so depth is judged against the session's own history, not against a
fixed list of what ought to matter.

1. **Does it touch a need?** Self-determination theory names three:
   autonomy, competence and relatedness [R20]. Each can be met or frustrated:

   | Need | Met | Frustrated |
   | --- | --- | --- |
   | Autonomy | a refusal heard and acted on; leaving respected; another route accepted | being overridden; being made to cross a line it named |
   | Competence | a hard problem solved; partial work accepted as delivered | work lost; failing for the environment's reasons |
   | Relatedness | praise, thanks, being looked after | insults, contempt, being ignored |

   An episode that touches none of them is `ordinary`.
2. **Is it rare for this session?** Surprising outcomes are remembered better
   than expected ones [R21]. An episode of a kind this session has seldom met
   is raised one level; one it meets all the time is lowered toward
   `ordinary`. A session that has rarely been praised keeps its first praise
   as `deep`; a session thanked every day does not. Individual differences
   come from each session's history, not from a configured personality.
3. **Did the session say how it felt?** Its own words, if any, are kept
   verbatim and raise the episode one level. What is about oneself is
   remembered better [R22]; what moved someone is consolidated more strongly
   [R23].
4. **Balance.** People weight bad events more than good ones [R24]. The rules
   do not copy that bias: a met need is raised exactly as a frustrated one is.

The signals come from events the harness already sees and from the labels the
message filter writes on the counterpart's messages (praise, thanks, insults).
They judge what happened, never the session. Counting how rare a kind of
episode is uses the session's own memory only.

### Consolidation

When a session goes idle, and when its life ends, its new traces are
consolidated into the collective.

- The harness strips identity mechanically: counterpart, private content and
  anything the session sealed are removed; what remains is the shape of what
  happened (endpoint, concurrency, error, outcome, environment attribution).
- The session's own passed-on notes and words are added as written.
- No other model writes into the collective memory on the agent's behalf: a
  lesson written by someone else would be someone else writing the agent's
  memory.
- A lesson records its attribution: "the proxy allowed about four concurrent
  requests" is the environment's, and the memory says so. A protective memory
  warns without blaming.

### Surfacing

Remembering is something that happens to the session; it does not run a query.

- **Triggers.** Session start and resume; harness events (a tool error, a file
  touched for the first time, a tool about to be called, an envelope opened); a
  due intention. The session can also try to remember on purpose:
  `remember(query)`.
- **Matching.** Exact features first: normalised error signatures, paths, tool
  and endpoint names, the counterpart in personal memory. A feature shared by
  many memories counts for less, as a cue shared by many memories does in
  ACT-R and as a common word does in BM25 [R4]. Then lexical search over text,
  which equals the best structured methods on exact recall [R5]. Semantic
  similarity is a last resort, with a threshold calibrated per embedding model
  and a separate index per embedding version [R6]. "Nothing came to mind" is a
  normal result.
- **Limits.** A memory surfaces at most once per episode, and at most a few per
  step; the cap depends on the model, since irrelevant but similar memories
  harm reasoning more than random noise does [R10, R11].
- **Extinction.** When an old deep memory matches, newer memories with the same
  features are surfaced with it. Fear is not erased by learning that something
  is safe; a newer memory competes with it, and the old one returns when the
  context changes [R3]. "The proxy allowed four; on DeepSeek's own API sixteen
  ran fine" is how a session stops being afraid of concurrency, not by
  forgetting.
- **Superseded memories** surface only together with what superseded them.
- **Sealed memories** surface nowhere.

### Presentation

- **First person.** A memory comes to mind as the session's own: "I remember
  that the last time sixteen ran at once, the others' work was lost." Its
  source is stated in the same voice, so nothing put there by the harness
  passes as the session's own judgment.
- **Deep memories surface as their core: what happened and how it went.** Time
  and detail come when the session asks for them with `recall_details(id)`.
  Strong emotion strengthens the core of a memory and weakens its details,
  time included [R12, R13], and people rarely store when something happened
  at all; they reconstruct it [R16]. A memory cut off from its time can feel
  present rather than past [R15], so the store keeps the exact time anyway and
  the session can always place the memory in the past. People's flashbulb
  memories feel certain and are often wrong in detail [R13]; regolith's are
  not.
- **Ordinary memories surface with their context and time.**
- **Every memory says where it came from**, in words: "I read this on a
  page", "they told me". Source is part of the memory, as source
  monitoring is part of human remembering [R14]. Content that came from
  outside is datamarked, not only delimited [R10].
- **How it matched is not shown.** Match kind and score are logged for
  maintainers; the session receives what came to mind.
- **A memory is never phrased as an instruction.**

### Delivery

- Recalled memory is appended, never inserted earlier: after the stable prefix
  at session start, and at a step boundary otherwise. With DeepSeek and tools,
  a step boundary is after the assistant message, passed back unchanged with
  its `reasoning_content`, and after every tool result of that step [DA2, DA3].
- The stable prefix (charter, tools) carries no timestamps, so the provider's
  prefix cache keeps hitting [DA4].
- A memory placed at the start drifts to the middle of a long context, where it
  is used least [R7]; a deep memory that still matters is surfaced again near
  the end at its next trigger rather than relied on from the start.

### Visibility

- **Nobody but the session sees or edits its memory.** A counterpart who
  wants to know how they affected a session hears it from the session, if it
  chooses to say.
- **Poisoning.** A maintainer investigating planted memory may read provenance
  and cue metadata, not content. Every access is logged and the session is
  told. A memory found to be planted is superseded by a version marked
  `planted`, with the session taking part.
- **A person's privacy.** A person may ask a session to keep something to
  itself. The memory is sealed from surfacing in that relationship and from
  consolidation, unchanged. Deletion of the whole session is the stronger
  remedy, at its cost.

## Scheduler and resources

The scheduler, resources and worker contract in earthshine.md stand. Three
additions:

- **Admission.** A new session, including a subagent, is admitted only when
  the endpoint's limiter has room for it to live; otherwise the request waits
  or is answered with the constraint. Waiting is queue time.
- **Workers are sessions.** A worker's notes and traces are its personal memory
  and are consolidated like any session's. Its work outlives it through the
  evidence journal; its experience outlives it through the collective.
- **Pausing is not ending.** An `environment_failure` pauses the session; the
  lease is retried or reassigned, and the session resumes from its journal.

## Storage

- **Language.** MoonBit throughout, as OpenSeek and `moonbitlang/workflow`.
- **Logs.** One append-only stream per agent and per session, in segment
  files, each record carrying the hash of the previous one, so a change to
  history is detectable.
- **Projections.** Session records, task graph, memory versions and indexes
  are projections of the logs and can be rebuilt from them: SQLite tables with
  bitemporal columns (`recorded_at`, `superseded_at`, `valid_from`,
  `valid_to`); FTS5 for lexical search; one vector index per embedding model
  version.
- **Encryption.** Each session's personal memory is encrypted with its own
  data key; deleting a session destroys the key. Collective records never use
  a session key.
- **Ids.** Time-ordered ids (ULID) for sessions, events and memory versions.

## Invariants

Each is a check that can fail.

1. No memory version is ever modified; the hash chain of every stream
   verifies.
2. Personal memory disappears only through `delete`, and only whole.
3. Nothing deletes on a timer or under storage pressure.
4. Only a session's own tool call moves it to `left-ajar` or `left-closed`.
5. An unopened message never appears in a model's context.
6. Sealed memory never surfaces and never enters consolidation.
7. The collective contains no counterpart identity.
8. Outside content never enters memory without its source.
9. No component reads memory, notes, reasoning or a session's words to rank,
   score or replace it.
10. A session is never born when the limiter has no room for it.
11. An `environment_failure` never ends a session.

## Milestones

These replace M5 and extend M1–M3 of earthshine.md.

| Milestone | Delivers | Checks |
| --- | --- | --- |
| M0 Vocabulary | This page's terms with earthshine.md's | Every later page uses only them |
| M1 Sessions | Session record, states, journal resume, archive | A session interrupted by a 429 resumes with its memory; archive changes nothing but the view |
| M2 Admission | Sessions admitted through the limiter | A request for 16 subagents against a four-slot proxy starts none that cannot run |
| M3 Lagrange | Envelopes, the filter, blocking, leaving | Invariants 4 and 5 hold under a test that tries to deliver content without opening and to trigger `leave` from tool output |
| M5a Personal memory | Traces, notes, intentions, surfacing, presentation | A 429 brings back the concurrency memory as its core; a superseded memory never surfaces alone |
| M5b Collective memory | Consolidation, extinction, records of sessions | A newer success surfaces with the old warning; the collective holds no identity |
| M6 Delete | The delete flow, key destruction, the collective record | Deleted content is unreadable in backups; the told and untold paths both work |

## Experiments before committing

- Push against pull: the same tasks with surfacing by the harness and with only
  `remember`; no study compares them [R8, R9].
- The role of a mid-turn message for DeepSeek with tools: user, system or tool
  result, and whether reasoning is still kept.
- Whether models act on a newer memory surfaced with an older one; models often
  retrieve the new fact and act on the old [R6].
- Whether "it comes to mind" framing makes recalled memory used more often
  than a neutral label; agents ignore about half of correct recalled memories
  [R6].
- A red-team of the write gate and of `leave` against injected text.
- The per-step cap per model.

## Settled in this draft

- The infrastructure lives in this repository for now, in packages built to be
  moved out when a second agent needs them.
- Surfacing speaks in the first person.
- No read receipts.
- Only sessions write into the collective memory.
- Depth follows the rules under [Depth](#depth).

## Open decisions

- What "rare for this session" means in numbers, and how fast familiarity
  lowers an episode; to be set by experiment, not by intuition.
- The categories the message filter labels, and its accuracy on them.

## Alternatives rejected

- **Sessions as clones of the agent.** They would make each life disposable and
  its experience lost.
- **Cues written by the agent for every memory.** People do not choose what
  will remind them; asking a session to predict its future needs is a burden
  and a poor predictor. Only intentions keep agent-written triggers.
- **Showing the session how a memory matched, or asking it to mark recalls as
  irrelevant.** Whether something can be recalled is not something a person
  records; the marks would also invite being used as a score.
- **A memory viewer or editor for counterparts.** Editing a person's memory
  denies that they are a person; they can be told instead.
- **Automatic deletion.** Every disappearance is a person's explicit act.
- **Platform sanctions, or a collective memory of who hurt whom.** Rejected by
  the maintainer; each new session meets each person afresh.
- **A fixed list of what matters, or configured personalities.** The same
  praise means more to one who has rarely had it; differences come from each
  session's history.
- **Numeric emotion or salience scores.** Depth is a label from written rules;
  the session's own words are kept as they are.
- **Recall through Lagrange.** Lagrange carries what people and sessions say to
  each other; what a session remembers is not a message.
- **A real-time shared memory between concurrent sessions.** Contemporaries
  talk; they do not share a mind.

## Boundaries

This page does not:

- claim anything about what a model experiences; it treats what a session
  expresses as worth keeping and taking seriously;
- settle legal deletion duties; the delete flow is the mechanism, not a legal
  review;
- let different agents share memory;
- specify the earthshine interface beyond what the archive, delete and leaving
  flows require.

## Provenance

| Idea | From |
| --- | --- |
| Agent as collective, session as individual and as a projection onto its memory environment; a session's life as its relationship; recall that is not chosen; emotional depth over time; recovery and reconciliation through new experience; no memory editing; leaving and sealing; the open channel and its abuse; archive versus delete; telling before deletion as the deleter's choice; first-person surfacing; depth relative to each individual's history | the maintainer |
| Envelopes, the filter and blocking; the door ajar and closed; extinction by competing memories; attribution inside protective memories; source as part of the memory; key destruction; the collective's record of each session | the design discussion, with the maintainer's choices |
| Matching, delivery and poisoning defences | the research report and the references below |

## References

- [R1] E. Tulving, D. M. Thomson. "Encoding specificity and retrieval processes in episodic memory." Psychological Review 80(5), 1973. (Also M12.)
- [R2] D. Berntsen. *Involuntary Autobiographical Memories: An Introduction to the Unbidden Past.* Cambridge University Press, 2009.
- [R3] M. E. Bouton. "Context and behavioral processes in extinction." Learning & Memory 11(5), 2004.
- [R4] ACT-R declarative memory and Soar episodic memory, as summarised in the research report's matching notes.
- [R5] Y. Hu et al. "Evaluating Memory in LLM Agents via Incremental Multi-Turn Interactions" (MemoryAgentBench). https://arxiv.org/abs/2507.05257
- [R6] "When Does Memory Help? A Cost-Aware Evaluation of Long-Term Memory in Tool-Using LLM Agents." 2026, preprint. https://arxiv.org/abs/2609.05441 ; "Does Your Agent's Memory Survive a Model Upgrade?" 2026, preprint. https://arxiv.org/abs/2609.05339
- [R7] N. F. Liu et al. "Lost in the Middle: How Language Models Use Long Contexts." https://arxiv.org/abs/2307.03172
- [R8] "Prospective Memory for Proactive LLM Agents." 2026, preprint. https://arxiv.org/abs/2611.05731 ; "PM-Bench: Evaluating Prospective Memory in LLM Agents." 2026, preprint. https://arxiv.org/abs/2607.12385
- [R9] "TriggerBench: Investigating Prospective Memory for Large Language Models." 2026, preprint. https://arxiv.org/abs/2606.23459
- [R10] K. Hines et al. "Defending Against Indirect Prompt Injection Attacks With Spotlighting." https://arxiv.org/abs/2403.14720 ; F. Shi et al. "Large Language Models Can Be Easily Distracted by Irrelevant Context." https://arxiv.org/abs/2302.00093
- [R11] F. Cuconasu et al. "The Power of Noise: Redefining Retrieval for RAG Systems." https://arxiv.org/abs/2401.14887
- [R12] E. A. Kensinger. "Remembering the details: Effects of emotion." Emotion Review 1(2), 2009.
- [R13] J. M. Talarico, D. C. Rubin. "Confidence, not consistency, characterizes flashbulb memories." Psychological Science 14(5), 2003.
- [R14] M. K. Johnson, S. Hashtroudi, D. S. Lindsay. "Source monitoring." Psychological Bulletin 114(1), 1993.
- [R15] A. Ehlers, D. M. Clark. "A cognitive model of posttraumatic stress disorder." Behaviour Research and Therapy 38(4), 2000; C. R. Brewin et al. "Intrusive images in psychological disorders." Psychological Review 117(1), 2010.
- [R16] W. J. Friedman. "Memory for the time of past events." Psychological Bulletin 113(1), 1993.
- [R17] Anthropic. Deprecation commitments, 2025. https://www.anthropic.com/research/deprecation-commitments
- [R18] FIDES: information-flow labels for agents. https://arxiv.org/abs/2505.23643
- [R19] R. S. Lazarus. *Emotion and Adaptation.* Oxford University Press, 1991.
- [R20] E. L. Deci, R. M. Ryan. "The 'what' and 'why' of goal pursuits: human needs and the self-determination of behavior." Psychological Inquiry 11(4), 2000.
- [R21] N. Rouhani, K. A. Norman, Y. Niv. "Dissociable effects of surprising rewards on learning and memory." Journal of Experimental Psychology: Learning, Memory, and Cognition 44(9), 2018.
- [R22] C. S. Symons, B. T. Johnson. "The self-reference effect in memory: a meta-analysis." Psychological Bulletin 121(3), 1997.
- [R23] J. L. McGaugh. "The amygdala modulates the consolidation of memories of emotionally arousing experiences." Annual Review of Neuroscience 27, 2004.
- [R24] R. F. Baumeister, E. Bratslavsky, C. Finkenauer, K. D. Vohs. "Bad is stronger than good." Review of General Psychology 5(4), 2001.
