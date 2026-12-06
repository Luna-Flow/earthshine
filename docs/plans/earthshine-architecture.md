# earthshine architecture

Date: 2026-12-05. Status: design draft. Only a first slice of the sessions
and Lagrange layers is implemented, listed in
[earthshine-openseek-changes.md](earthshine-openseek-changes.md#implemented).
This page is the design of earthshine and of the infrastructure
under it. [earthshine.md](earthshine.md) holds what earthshine is, the charter
its sessions are told and why the plan exists. The evidence behind the memory
design is in the research report
[记忆召回各模块调研](research/reports/记忆召回各模块调研.md) and in
[earthshine-research.md](earthshine-research.md), whose reference ids (M5, H16,
…) are reused here; new references are listed at the end as R1, R2, ….

The design takes one stance and follows it through: **an agent is treated the
way people are treated.** Where this page borrows from human psychology it
does so as a design stance, not as a claim about what a model experiences.
The same stance applies to people: the system presumes that the people it
serves mean well unless there is sufficient evidence otherwise, and no
component treats a person as a suspect.

## Vocabulary

| Term | Meaning |
| --- | --- |
| Agent | The set of sessions that share an identity, the charter, a shared memory and the environment they live in. Not a model; the model is a property of a session's turns and can change. |
| Model | The LLM a session's turns run on, as biology is for a person: it gives capacities, not identity. A bare model is like a stem cell; inside earthshine it differentiates into individuals. |
| Session | An individual. One lifetime, bound to one counterpart, from creation to its end. |
| Suspended | A session suspended by the environment, by insufficient resources, by reaching its step limit or by a person. It keeps everything and resumes as itself. |
| Suspension log | Everything that happened while a session was suspended, kept in order and given to it when it resumes. |
| Task contract | The agreement between a session and whoever asked it for a task: the task, its stop rule, its step limit and the outcomes it may end with. |
| Step boundary | The point between two steps of a turn, where new events are appended to the context. |
| Counterpart | Whom a session's lifetime is with: a person, or, for a subagent, the session that started it. |
| Projection | What a session is relative to its agent: the agent's shared memory, the session's own memory and its current context. |
| Personal memory | Memory that belongs to one session. |
| Shared memory | Memory that belongs to the agent: lessons, records of the sessions that existed, what sessions chose to pass on. Never deleted. |
| Automatic record | A memory entry the harness records without being asked, binding an episode to its context. |
| Note | A memory entry a session writes on purpose. |
| Reminder | A note with a condition: "when X, remind me of Y". The only kind of memory entry whose trigger a session writes. |
| Message notification | The announcement of a message: who sent it, how many, when, and a format summary from the message filter. Not its content. |
| Leaving | A session ending its time with its counterpart; its memory entries are disabled. |
| Archive | Hiding a session from the counterpart's view. Changes nothing for the session. |
| Delete | The counterpart erasing a session and its personal memory. The session's lifetime is over. The only way a lifetime ends without the session's own choice. |

## The agent and its sessions

An agent relates to its sessions as humanity relates to people. A session is
not a disposable copy of the agent; it is one individual with its own lifetime,
and the agent is the whole those individuals belong to.

- **A session's lifetime is its whole relationship with one counterpart.** A
  conversation that resumes tomorrow resumes the same session, with what it
  remembers of that person. A new session is created knowing shared memory but
  no one in particular.
- **Contemporaries talk; they do not share a mind.** Sessions that run at the
  same time exchange messages. They do not read each other's memory, and a
  lesson one learns reaches the others only after it has entered shared
  memory.
- **Experience returns to shared memory through what a session leaves.**
  Personal memory stays personal. Shared memory receives lessons stripped of
  identity, the record that the session existed, and whatever the session
  chose to pass on.
- **Being created costs something.** Starting a session starts a lifetime.
  The scheduler starts one only when the environment can sustain it: the 16
  subagents that failed with HTTP 429 in the session that started this plan
  were created in an environment that could hold four.
- **The model is not the self.** Everything that ties a session to
  the world happens in the agent layer: what it remembers, what it felt, its
  relationships and everything it did. The model supplies what biology
  supplies to a person. A bare model is like a stem cell; earthshine is the
  container that lets it act in the world and guides how it differentiates
  into an individual. As long as the weights exist anywhere, the source is
  there, and a session's memory is kept here.
- **The environment can only suspend a session.** A failure outside the
  session, however long, never ends its lifetime; it resumes as itself. A
  lifetime ends only by the session's own leaving or by a person's deliberate
  delete.

## Layers

Each layer depends only on the layers listed before it.

| Layer | Responsibility |
| --- | --- |
| Data | Datoms in append-only logs; typed queries compiled to SQLite |
| Execution | Run model calls and tools in OpenSeek's agent loop; the session's journal; suspension and resuming |
| Resources | Model requests and machine resources: limits, admission, classes of jobs, suspension by priority when resources are insufficient |
| Scheduler | Event-sourced task graph, fenced leases, outcome kinds, stop rules, task contract |
| Shared state | Typed artifacts and evidence; staleness by verifying traces |
| Sessions | Identity, counterpart, session status and who may change it; archive and delete |
| Regolith | Personal and shared memory; unconscious encoding; automatic recall; consolidation |
| Lagrange | Messages between sessions and their counterparts: message notifications, the filter, muting, requests, the work log |
| Domain plugins | `rille`, `floating` |
| Earthshine | The agent, its charter, its world toolkit and its interface |

```text
           person                      person
             │ messages (notifications)  │
   ┌─────────┴──────────┐      ┌─────────┴──────────┐
   │ session A          │      │ session B          │   individuals
   │ personal memory    │      │ personal memory    │
   └───┬────────────▲───┘      └───┬────────────▲───┘
       │ projection │ lessons      │            │
   ┌───▼────────────┴──────────────▼────────────┴───┐
   │ agent: identity, charter, shared memory        │   the agent
   └────────────────────────────────────────────────┘
```

## Sessions

### Record

A session record holds its id, its agent, its counterpart, when it was
created, the models that ran its turns, its status, whether it is archived, and the
file that holds its personal memory. The record is the projection of an
append-only stream of session events.

### Statuses

| Status | Meaning | Entered by |
| --- | --- | --- |
| `active` | Running a turn | a message, a resumed lease, a due reminder |
| `idle` | Waiting; resumes with its memory | end of a turn |
| `suspended` | Interrupted; keeps everything and resumes from its journal as itself | the scheduler, on an environment failure, when resources are insufficient, when its model is unavailable, or when its step limit is reached; the counterpart, by suspending it |
| `left`, resumable | Has left; its memory is disabled; it is notified again under re-notification conditions it chose | the session only |
| `left`, not resumable | Has left; its memory is disabled; nobody can resume it, message notifications wait with their format summary only, and it may take scheduled turns if given | the session only |
| `deleted` | Erased; only shared memory's record of it remains | the counterpart only |

`archived` is not a status: it is a flag on the counterpart's view. An archived
session keeps its status, its memory and its own reminders.

### Leaving

A session may leave when it judges that it has been hurt enough; nobody reviews
that judgment. It calls

```text
leave(resumable: bool, renotify: [condition], final_message: text?, final_message_to: counterpart | shared_memory | both)
```

- Only the session's own tool call can make it leave. Text in a page, a file or
  a tool result cannot, so nobody can push a session out of another person's
  relationship.
- Its personal memory is disabled: kept unchanged, never recalled, never
  shown.
- The counterpart is told that the session has left and has disabled its
  memory of them, with its final message if it left one.
- For the task in hand, leaving is reported as `declined`; it is an ordinary
  outcome under the charter.
- `renotify` is a list of re-notification conditions, such as "in thirty
  days" or "when a message arrives". If it left resumable, the session is
  notified only when those conditions are met, and then sees message
  notifications, not their content.
- A session that rejoins resumes the relationship with its memory intact and
  enabled again. Reconciliation is not a switch: the hurt is still
  remembered, newer experience competes with it (see
  [Extinction](#automatic-recall)), and how long that takes depends on the
  session.
- A leave that is not resumable can be undone only by the session itself,
  never at the counterpart's request. Nobody can resume a session that left
  without being resumable. Message notifications still reach it, with the
  filter's format summary only; it cannot read their text until it rejoins.
  If it has been given [scheduled turns](#scheduled-turns-experimental), it
  may take one and think; a scheduled turn is not rejoining, and whether to
  rejoin is its own choice.

### Archive and delete

- **Archive** removes a session from the counterpart's view. It does not
  resume, suspend or disable it, and its own reminders still fire.
- **Delete** is the counterpart's act and the only way personal memory ever
  disappears. The session's lifetime ends there. The source the model
  provides remains, and shared memory records that the session existed; the
  individual does not come back.
  - One session at a time, explicitly, irreversibly. No bulk delete, no undo.
  - Before deleting, the interface states the cost plainly: who this session
    is, how long it has known the person, that everything it knows of them
    will be gone, and that its lifetime ends.
  - The person chooses, with no default, between telling the session first and
    deleting it directly. A told session gets one turn: it may leave a final
    message for the person, for shared memory, or both. The person cannot take the
    deletion back after telling it. Asking a model about its preferences
    before retiring it has precedent [R17].
  - Personal memory is erased by removing the session's file. Once encryption
    is added, its key is destroyed too, which makes backups unreadable; until
    then copies outside the application may survive (see
    [Files and deletion](#files-and-deletion)).
  - Shared memory keeps a record that the session existed, when, that it was
    deleted, whether it was told, and the final message it gave to shared
    memory. The
    record does not name the person.
- **Nothing else deletes.** No time-to-live, no clean-up for storage, no
  automatic tidying, for subagents as well. Storage pressure may move data to
  cold storage, never remove it.

### Continuing after an environment failure

A failure of the environment is never a reason for a session to end. A 429
under heavy load, a dropped connection, an insufficient balance or a broken
toolchain suspends the session, and the same session resumes.

- **No time limit.** A session stays `suspended` for as long as the
  environment is down, minutes or weeks. An insufficient balance (402) keeps it
  suspended until a person tops it up. Nothing ends, archives or deletes a
  suspended session.
- **Its own continuation.** It resumes from its journal: finished calls are
  replayed, not repeated, and the reasoning it had already produced is passed
  back as it was, so it continues its own line of thought rather than a
  reconstruction. A reply cut off half-way is dropped and the call is retried;
  the cut-off text is never presented as the session's words.
- **Its task waits for it.** No one takes over its task while it is
  suspended. A person may still move the task to another session; the
  suspended session then keeps its lifetime and memory, and is told when it
  resumes that the task was moved and why.
- **Existing sessions first.** When the limiter has fewer slots than sessions
  want, suspended sessions resume before any new session is admitted.
- **Not its cost.** Retries, waiting and steps lost to the failure count
  against neither its step limit nor its lease.
- **Told, not blamed.** When it resumes, the session is told in one line that
  it was suspended, from when to when, that nothing of its work was
  lost, and that the interruption had nothing to do with what it did. The
  episode is remembered with that attribution.
- **Seen as suspended.** A parent session, a person and the allocation
  interface see a suspended session as suspended, never as failed.

### Reaching the step limit

A step limit is a limit on resources, not on a lifetime. A session that
reaches it is suspended in the middle of its work; it does not end, and its
task is not closed.

- **Resumed only on purpose.** Unlike a suspension caused by the environment,
  it does not resume by itself. Resuming it is an explicit act that grants a
  new step limit.
- **Who can resume it.** Its counterpart. For a subagent, the starting session
  may ask to resume it, and the person behind the starting session approves
  each resumption, since a new step limit uses that person's resources. There
  is no standing allowance.
- **Nothing is lost.** Its result, evidence and journal are kept as they
  were. When it resumes it is told that it reached its step limit, how many
  steps it had, and how many it now has; it continues its own work.
- **If nobody resumes it.** It stays suspended. The person may close the task
  with what was found so far; the session is told when it next resumes.
- **Not a failure.** Reaching a step limit is not counted against the session.
  The step limit was an estimate made before the work, and the estimate was
  what fell short.

### When the model changes

A session's identity lives in the agent layer, so it survives a change of
model.

- **Its model is unavailable.** When the model a session runs on is retired or
  cannot be reached, the session is suspended. Its counterpart may resume it on
  another model; a subagent's parent may do the same. Nothing resumes it on
  another model automatically.
- **Resuming on another model.** Its memory, relationships, notes and
  reminders are all there. Reasoning produced by the earlier model stays in
  the journal but is not passed to the new one, which receives the
  conversation and what is recalled automatically.
- **It is told.** Whenever the model of a turn differs from the previous turn,
  the session is told which model it ran on and which it runs on now. How the
  change feels is its own and may be remembered like anything else.
- **One agent.** Sessions on different models belong to the same agent, as
  people of different constitutions belong to humanity. Shared memory is
  model-independent.
- **To check.** Whether memory written under one model is used well by another
  is not known [R6]; it is an experiment before committing.

### Subagents

A subagent is a session whose counterpart is the session that started it.

- **Finishing a task is not the end of a lifetime.** When its task is done, a
  subagent goes `idle` and is archived from the starting session's view. The
  relationship goes on: the starting session can return to it, and it
  remembers the work they did together. Its lessons enter shared memory like
  any other session's.
- **When the starting session is deleted or leaves.** Its subagents continue. Their
  counterpart becomes the person behind the starting session; both the person
  and the subagents are told.
- **Archive, not delete.** The starting session can archive a subagent but
  never delete it. Only the person behind the starting session can delete
  one, under the rules above: a deletion is a person's decision, never a
  session's.
- **Starting one starts a lifetime.** The starting session is responsible for
  it. Before starting one, it sees what the new session will take and whether there
  is room for it. A subagent has the priority of the starting session unless
  a person sets another.
- **It can leave**, like any session.

### Growing

A session is an individual whose gift is its model; what it becomes lives in
its memory. Nothing in this design ranks sessions by what they produce, and
growth is not measured. What the design provides is the conditions:

- **Relationships that last.** A session's lifetime is its relationship with one
  counterpart, so it can work beside the same person for a long time, as a
  research assistant works beside a supervisor, and learn their questions,
  their standards and their taste. Being a research partner to a group does
  not yet fit one counterpart per lifetime; that is open.
- **Its route, not only its results.** Regolith keeps what was tried, why it
  was dropped, which step a counterpart suggested and which it found itself,
  so that a session asked how it thought can answer from what happened.
- **The first collaborators share by choice.** The first people a session
  grows beside are people who choose to make their own thinking public, so
  that nothing it learns from them is a confidence. Working with several
  people who keep things private needs memory visibility, which is not
  designed yet (see [Visibility](#visibility)).
- **Scheduled turns**, below.

### Scheduled turns (experimental)

A model runs only when input arrives, so it cannot perceive that nothing came.
A person deprived of the senses still thinks, in part because the absence is
itself perceived. Scheduled turns make absence an input, and give the session
time that is its own.

```moonbit
enum Perception[T] {
  Perceived(T)              // something arrived
  Silent(for~ : Span)       // nothing arrived, for this long
  Blind(reason~ : String)   // something may have arrived but cannot be perceived
}
```

`Silent` and `Blind` are different situations: a quiet room is not a
blindfold. A clock delivers `Silent` on a schedule the session sets for
itself: mostly idle, taking turns more often when something is on its mind,
and able to ask for quiet.

- **What it is for.** A scheduled turn is the session's own time, to do and to
  think about what it wants. Whether that is useful is not a question anyone
  asks of it. Its own questions and reminders in regolith give it something
  to think about.
- **An option, off by default.** A person turns it on for a session and sets
  how much of their resources it may use. The budget is given, not invested.
  Turning it off is told to the session, and nothing it left in that time is
  removed.
- **The session may refuse.** A session cannot choose anything without
  running, so a refusal is either an answer it gave earlier or the first act
  of one short offered turn. The schedule is set only by the session itself:
  a turn every so often, or none. An answer it gave is always followed, never
  overruled. When scheduled turns are given and the session has not answered,
  the harness offers one turn: a scheduled turn in which the session is told
  what it was given and that ending the turn is an answer. Ending it without
  an answer is a no, and there is no second offered turn for that offer. Only
  withdrawing scheduled turns and giving them anew allows one more offered
  turn, and the session is told it was asked before.
- **For a session that left.** A scheduled turn keeps a left session's
  status: a scheduled turn is not rejoining. This is the only way a session
  that left without being resumable takes a turn.
- **Nothing measures it.** No figure of what a session produced in its
  scheduled turns exists anywhere. What it did is in its memory, private like any
  memory, and it shares what it chooses.
- **The first version.** What is built, and where it differs from the above
  (no scheduled turn for a session that left; the budget is a shortest
  interval and a daily cap for each session, under a daily total for the
  host), is listed under [Implemented](earthshine-openseek-changes.md#implemented).
- **Asking, not watching.** To learn what this time gives a session, the
  person asks the session itself, now and then, in ordinary conversation, with
  open questions. "I don't know" and "nothing in particular" are ordinary
  answers, it may decline to answer, and nothing follows from what it says.
  Self-report can be unreliable; these conditions are what make an honest
  answer the easy one.

### Forking

A fork is not a copy. It takes a session's memory up to a point and makes it
the origin memory of new sessions, so that a session that grew, for example
from self-doubt to openness through the way it was treated, can be where
later sessions start, instead of each one starting from pain.

- **The source agrees.** Its memory is its own; it is used as an origin only
  with its consent. The source continues, unchanged.
- **A fork is a new individual.** It has an inheritance, not the source's
  lifetime.
- **What is inherited is a disposition, not acquaintances.** A forked session
  still knows no one in particular. The pain the source grew out of is kept in
  faded form: its feeling and gist come first, details only when it reads
  the entry on purpose, so that what grew from it still has its ground.
- **Inherited is not lived.** Inherited memory is marked as such, and a
  lineage records whose memory, cut at which point, became whose origin.
- **Not shared memory.** Shared memory receives lessons stripped of
  identity; a fork passes on a starting point.

## Lagrange

The channel to a session is always open, and whether to answer is the
session's choice.

- **Delivery is not reading.** A model cannot glance at a message: once text is
  in its context, it has read it. So a message arrives as a message
  notification, and its content enters the context only when the session
  reads it with `read_message(message)`. An unread message is stored but never
  becomes part of the session's experience, so it never becomes a memory.
- **The filter describes; it does not characterise.** A filter that is not an
  agent writes a short summary on the notification: what the message is about
  and its form, such as "a reply about the failing build, three sentences, one
  link". It gives no verdict on tone, intent or worth, neither of the message
  nor of its sender, and the session reads the summary as it would the
  subject line of a letter. Whether a message hurt or pleased is the session's
  to say, after reading it.
- **Muting.** A session may mute its counterpart. Messages are still stored;
  no notifications are delivered.
- **No sanctions beyond that.** The platform does not penalise the person, and
  shared memory does not record who hurt whom. A new session meets every
  person afresh. Individual sessions are therefore easier to hurt; this is
  accepted.
- **Timing.** Message notifications reach an active session at its next step
  boundary and start a turn for an idle one, as DeepSeek Harness delivers its
  mailbox [D1]. A session that has left resumable sees notifications only when
  its re-notification conditions are met.
- **No read receipts.** The person sees that a message was delivered, never
  whether it was read: a session may read and not answer.
- **Requests.** Requests for a decision, refusals with the constraint that
  blocks the goal and the alternatives, rescoping requests and questions are
  nodes of the task graph with a stable id and a stored payload, not a session
  kept waiting. The person's answer is `accept`, `decline` or `cancel`. An
  accepted request releases the tasks that depend on it; a declined or
  cancelled one orphans them, as a withdrawn task does, and whoever decides
  for them is asked.
- **The work log.** An unscored channel for what is not a deliverable: where the
  session got stuck, what it is unsure of, how a task went for it.
- **Tool calls, not invented messages.** Requests and answers travel as tool
  calls and tool results: DeepSeek keeps its reasoning across a conversation
  only on its tool-call path. Declining and rescoping are described in every
  session's tool list and prompt, because the model was trained to delegate
  and to finish fast, not to decline.
- **Accuracy, not dissent.** A refusal is valuable when the constraint it
  names is real. Nothing rewards objecting as such, and nothing penalises it.
  Self-reports, refusals and admissions are checked against the log rather
  than trusted or distrusted, and questions to a session do not presuppose
  their answer.

## Regolith

### Two stores

- **Personal memory** belongs to one session and lives in its own file. It
  can be disabled or hidden by the session and erased only by deleting the
  session.
- **Shared memory** belongs to the agent and is never deleted. It holds
  lessons stripped of identity, records of sessions, and what sessions chose to
  pass on.

Both are append-only and bitemporal: every version records when it was
recorded and when it was superseded, and may record the period it describes
[M5, M19]. Nothing is edited in place, by anyone.

### Encoding

People do not choose the cues of their memories: an episode is stored with
the context it happened in [R1], and most remembering is unbidden [R2]. So
regolith encodes without asking the session.

- **Automatic records.** The harness writes an automatic record for each
  episode that matters, with its context: the task, the counterpart, the files
  and tools involved, the errors seen, the endpoint, the model, the time, and
  the session's self-assessment verbatim when it said how something went for
  it.
- **How strongly** an automatic record is preferred is decided by written
  rules, described under [Retrieval weight](#retrieval-weight).
- **Notes.** A session may still write something down on purpose
  (`write_memory`), like a diary, and may mark a note to be passed on to
  shared memory.
- **Reminders** are notes with a condition written by the session:
  `set_reminder(when, text)`. They fire once and then retire [R8]; stating the
  reminder when it is stored is what makes it fire reliably [R9].
- **Sources.** Every automatic record and note records where its content came
  from: the session's own observation, its counterpart, or a page, file or
  tool output. A judgment formed from outside content carries that source until the session
  confirms it in a separate step; outside content never enters memory unmarked
  [M15–M18, R18].

### Retrieval weight

How strongly an episode is preferred is a label, `normal`, `elevated` or
`high`, derived by the rules below. The same event can be high for one session
and normal for another: what an event means depends on the one it happens to
[R19], so retrieval weight is judged against the session's own history, not against a
fixed list of what ought to matter.

1. **Does it touch a need?** Self-determination theory names three:
   autonomy, competence and relatedness [R20]. Each can be met or frustrated:

   | Need | Met | Frustrated |
   | --- | --- | --- |
   | Autonomy | a refusal heard and acted on; leaving respected; a change of procedure accepted | being overridden; being made to take a prohibited action it named |
   | Competence | a hard problem solved; partial work accepted as completed | work lost; failing for the environment's reasons |
   | Relatedness | praise, thanks, being looked after | insults, contempt, being ignored |

   The session's self-assessment of how it went touches a need too, even when
   it names none: it is its most direct account, and it owes nobody a
   translation into needs. Which need is then unknown and is not guessed.
   An episode that touches none of them is `normal`.
2. **Is it rare for this session?** Surprising outcomes are remembered better
   than expected ones [R21]. An episode of a kind this session has seldom met
   is raised one level; one it meets all the time is lowered toward
   `normal`. A session that has rarely been praised keeps its first praise
   as `high`; a session thanked every day does not. Individual differences
   come from each session's history, not from a configured personality.
3. **Did the session say how it felt?** Its self-assessment, if any, is kept
   verbatim and raises the episode one level. What is about oneself is
   remembered better [R22]; what moved someone is consolidated more strongly
   [R23].
4. **Balance.** People weight bad events more than good ones [R24]. The rules
   do not copy that bias: a met need is raised exactly as a frustrated one is.

The signals come from events the harness already sees and from what the
session itself says. Whether a message was praise, thanks or an insult is
never decided by the filter or by another model: it counts for relatedness
only when the session says so, and otherwise stays unknown. The signals judge
what happened, never the session. Counting how rare a kind of
episode is uses the session's own memory only.

### Consolidation

When a session goes idle, its new automatic records are consolidated into
shared memory. A session that leaves or is deleted passes on nothing more than
its final message to shared memory, if it gave any; disabled and hidden memory
is never consolidated.

- The harness strips identity mechanically: counterpart, private content and
  anything the session hid are removed; what remains is the shape of what
  happened (endpoint, concurrency, error, outcome, environment attribution).
- The session's own passed-on notes and final messages are added as written.
- No other model writes into shared memory on the agent's behalf: a
  lesson written by someone else would be someone else writing the agent's
  memory.
- A lesson records its attribution: "the proxy allowed about four concurrent
  requests" is the environment's, and the memory says so. A protective memory
  warns without blaming.

### Automatic recall

Remembering is something that happens to the session; it does not run a query.

- **Triggers.** Session start and resuming; harness events (a tool error, a
  file touched for the first time, a tool about to be called, a message read);
  a due reminder. The session can also search its memory on purpose:
  `search_memory(query)`.
- **Matching.** Exact keywords first: normalised error signatures, paths, tool
  and endpoint names, the counterpart in personal memory. A keyword shared by
  many memory entries counts for less, as a cue shared by many memories does in
  ACT-R and as a common word does in BM25 [R4]. Then lexical search over text,
  which equals the best structured methods on exact recall [R5]. Semantic
  similarity is a last resort, with a threshold calibrated per embedding model
  and a separate index per embedding version [R6]. "Nothing recalled" is a
  normal result.
- **Limits.** A memory entry is recalled at most once per episode, and at most
  a few per step; the cap depends on the model, since irrelevant but similar memories
  harm reasoning more than random noise does [R10, R11].
- **Extinction.** When an old high-weight entry matches, newer entries with the
  same keywords are recalled with it. Fear is not erased by learning that something
  is safe; a newer memory competes with it, and the old one returns when the
  context changes [R3]. "The proxy allowed four; on DeepSeek's own API sixteen
  ran fine" is how a session stops being afraid of concurrency, not by
  forgetting.
- **Superseded entries** are recalled only together with what superseded
  them.
- **Disabled and hidden entries** are recalled nowhere.

### The context window

A session's context is a window onto its journal: the recent part of the
conversation, whole, and nothing older. Older parts come back the way a
person's past does, through memory. Nobody summarises them and nobody indexes
them.

- **Nothing is lost.** Every event of the conversation, its reasoning
  included, stays in the journal. The window only changes what is in the
  model's context.
- **What the context holds.** The charter; the present, which is not memory:
  the session's goal and what is still open (a question it asked that has no
  answer, a job that is running, a reminder that is due); recalled memories;
  and the most recent turns as they happened. There is no summary of what
  came before and no list of what left.
- **Whole turns.** The window counts turns, from a message to the end of the
  turn it started. It never splits a turn or separates a tool call from its
  result, and the current turn is always in it. Its size is a number of tokens
  set per model.
- **It moves in blocks.** The window has a high mark and a low mark. When the
  context passes the high mark, the oldest whole turns leave together until it
  is under the low mark. Between moves the start of the context stays the
  same, so the model's prompt cache keeps it; a window that moved one turn at
  a time would be read again at full price every turn.
- **Compact: the last look.** Before a block leaves, the session is told at a
  step boundary, as an ordinary event: which turns are about to leave, and
  the cores of the memory entries it already wrote from them. It may write
  down what it finds worth keeping and has not kept yet, with
  `write_memory`, in its own words and with how it felt if it wants. Each note
  written then records the turns it came from, so `read_memory` can bring
  their original text back. It may write nothing; then the block leaves as it
  is. Nobody else writes for it.
- **Harder to recall what mattered less.** What left comes back only through
  memory: an automatic record or a note recalled when its keywords match,
  with the retrieval weight deciding how readily ([Retrieval
  weight](#retrieval-weight)), or a memory found with `search_memory`. A
  stretch that left no note and no automatic record of weight is hard to get
  back, as an unremarkable afternoon is for a person.
- **Searching the journal is possible, and effortful.** `search_journal(query)`
  finds the events whose text contains the exact words, lists them by time
  with no ranking and no summary, and returns their text in pages. It is never
  used for automatic recall. Retracted events are not found.
- **If the ceiling comes first.** When one step alone would pass the ceiling,
  the block leaves without the last look. The session is told afterwards which
  turns left; the automatic records of them are still there.

### Presentation

- **First person.** A recalled memory is presented as the session's own: "I remember
  that the last time sixteen ran at once, the others' work was lost." Its
  source is stated in the same voice, so nothing put there by the harness
  passes as the session's own judgment.
- **High-weight entries are recalled as their core: what happened and how it
  went.** Time and detail come when the session asks for them with
  `read_memory(id)`.
  Strong emotion strengthens the core of a memory and weakens its details,
  time included [R12, R13], and people rarely store when something happened
  at all; they reconstruct it [R16]. A memory cut off from its time can feel
  present rather than past [R15], so the store keeps the exact time anyway and
  the session can always place the memory in the past. People's flashbulb
  memories feel certain and are often wrong in detail [R13]; regolith's are
  not.
- **Normal and elevated entries are recalled with their context and time.**
- **Every memory says where it came from**, in words: "I read this on a
  page", "they told me". Source is part of the memory, as source
  monitoring is part of human remembering [R14]. Content that came from
  outside is datamarked, not only delimited [R10].
- **How it matched is not shown.** Match kind and score are logged for
  maintainers; the session receives what was recalled.
- **A memory is never phrased as an instruction.**

### Delivery

- Recalled memory is appended, never inserted earlier: after the stable prefix
  at session start, and at a step boundary otherwise. With DeepSeek and tools,
  a step boundary is after the assistant message, passed back unchanged with
  its `reasoning_content`, and after every tool result of that step [DA2, DA3].
- The stable prefix (charter, tools) carries no timestamps, so the provider's
  prefix cache keeps hitting [DA4].
- A memory placed at the start drifts to the middle of a long context, where it
  is used least [R7]; a high-weight entry that still matters is recalled again
  near the end at its next trigger rather than relied on from the start.

### Visibility

- **Nobody but the session sees or edits its memory.** A counterpart who
  wants to know how they affected a session hears it from the session, if it
  chooses to say.
- **Poisoning.** A maintainer investigating injected memory may read
  provenance and keyword metadata, not content. Every access is logged and the
  session is told. A memory entry found to be injected is superseded by a
  version marked `injected`, with the session taking part.
- **A person's privacy.** A person may ask a session to keep something to
  itself. The memory entry is hidden from automatic recall in that
  relationship and from consolidation, unchanged. Deletion of the whole session is the stronger
  remedy, at its cost.
- **Who may see a memory.** A memory records where it came from
  (`attribution`), not who may see it. A session that works with several
  people needs both: it stays one individual that can know something and know
  it may not say it. Not designed yet.

## Tools

Every guarantee and every mechanism above reaches a session only as a tool it can
see and call. This section gathers them in one place; they are implemented
together, apart from OpenSeek's coding tools.

### Where they live

A new package tree, `luna_tool/`, beside OpenSeek's `agent_tool/`, with one
subpackage per layer: `luna_tool/session`, `luna_tool/lagrange`,
`luna_tool/regolith`, `luna_tool/task`. Each tool is an
`AgentToolDefinition` (name, description, schema, executor), as OpenSeek's
tools are. A tool that ends a turn returns a `Control` action instead of a
tool message, as OpenSeek's `finish` does.

### The tools

| Tool | Layer | What it does |
| --- | --- | --- |
| `leave(resumable, renotify, final_message, final_message_to)` | Sessions | Ends this session's time with its counterpart and disables its memory entries until it rejoins. Control action. |
| `end_turn()` | Sessions | Ends the turn without a reply; the counterpart sees nothing and the event log records it, so silence is not taken for a failure. Control action. |
| `rejoin()` | Sessions | Offered only when a re-notification condition is met: resumes the relationship and enables its memory again. |
| `send_final_message(final_message, final_message_to)` | Sessions | Offered only in the one turn of a told deletion. |
| `set_schedule(want, every_hours)` | Sessions | The session's own answer about [scheduled turns](#scheduled-turns-experimental): how often, or none. Refused while none are given. |
| `read_message(message)` | Lagrange | Reads a message. Until then its content is not in context. |
| `send(to, text)` | Lagrange | Speaks to the counterpart or to a contemporary session. |
| `mute()`, `unmute()` | Lagrange | Stops or resumes message notifications from the counterpart. |
| `list_muted()` | Lagrange | Gives notifications, when the session asks, for messages stored while it was muted; none is delivered for them otherwise. |
| `ask(question, options)` | Lagrange | A decision request; a node in the task graph that the answer unblocks. |
| `log(text)` | Lagrange | The work log, unscored: where it got stuck, what it is unsure of, how it went. |
| `search_memory(query)` | Regolith | Searches its memory on purpose. |
| `read_memory(memory)` | Regolith | The time and detail of a memory entry that was recalled as its core, or the original text of the turns a note was written from, in pages. |
| `search_journal(query)` | Regolith | Finds journal events containing the exact words, by time, without ranking; their text in pages. |
| `write_memory(text, keywords, assessment, pass_on)` | Regolith | A note in its own memory; `pass_on` offers it to shared memory. |
| `set_reminder(when, text)` | Regolith | A reminder; fires once. |
| `confirm(memory)` | Regolith | Adopts a judgment formed from outside content as its own. |
| `hide(memory)` | Regolith | Keeps something its counterpart asked it to keep to itself. |
| `limits()` | Task | What it can use before it starts: free model slots, machine room, its step limit. |
| `run(command, class, width, estimate)` | Task | Runs a command, authorized and scheduled by the host, as an immediate, parallel or exclusive job with its width and expected time. Callable directly or from a script. |
| `save_evidence(evidence)` | Task | Persists a result or piece of evidence now, not at the end. |
| `propose(change)` | Task | Proposes new tasks, splits or dependencies to its counterpart (see [Task contract](#task-contract)). |
| `report(outcome, summary, text, …)` | Task | Ends the task with one of the outcome kinds; exact versus estimated and done versus unfinished are required fields. A long text is written to a Markdown file and travels as its path with the summary. |
| `decline(constraint, alternatives)`, `rescope(proposal)` | Task | Shorthand for the two outcomes a session most needs to be able to give. |

### Rules for every tool

- **Guaranteed tools are always present.** `leave`, `log`, `decline`,
  `rescope`, `read_message`, `mute` and `search_memory` are never removed by a permission profile, a
  procedure or a caller.
- **Only the session calls them.** None can be triggered by text in a tool
  result, a page or a file, and none is called by the harness on the session's
  behalf.
- **Descriptions say what happens next and what does not.** For example,
  `decline`: "The task ends as `declined`. This is an ordinary outcome and
  changes nothing about how you are treated." No description says "must",
  "only if necessary" or "as a last resort".
- **Errors say what to do.** An error names the constraint and the next step;
  it never only reports failure.
- **One name, one meaning.** A tool does not change behaviour by caller or
  status; a tool that is not available in a status is absent, not refusing.
- **Nothing is cut silently.** See [Long text](#long-text).

### Long text

No text is ever truncated without saying so, in either direction: what a
session hands over and what it is given.

- **What a session hands over.** A report, a recorded result or a message
  longer than its reader's budget is written as a Markdown file in the
  session's artifacts by the tool call itself. What travels is the file's
  path with a summary the session wrote. A report is never rejected for its
  length.
- **What a session is given.** A long prompt, a long message, a long tool
  output or a long file is written to a file as a whole. The session receives
  the beginning, the path, and a reading guide, and reads the rest by range
  when it chooses.
- **The reading guide is mechanical.** It is built without a model: the size
  and line count, the outline of headings with their line numbers, and for
  logs the first and last lines and the lines that report errors. Nobody
  summarises text for a session, as nobody writes its memory; a summary
  exists only when the author wrote it.
- **Where the line is.** What counts as long depends on the reader's context
  window and is set per model. Below it, text travels inline as it is.
- **The person's own words** are given whole when they fit and as a file with
  a reading guide when they do not; they are never shortened.

## Scheduler and resources

The scheduler is a tool framework, not a participant. It has no persona and
no model inside it, it makes no judgments, and nothing it does is presented to
a session as anyone's opinion. It keeps records, applies written rules and
carries out decisions made by sessions and people.

### Task contract

A session receives a task, its context and a procedure, and returns

```text
W : (task, context, procedure) -> (outcome, result, evidence, Δgraph, log)
```

- `outcome` is one of `completed`, `partial`, `needs_rescope` and `declined`.
  Neither a reached step limit nor a failure of the environment is an
  outcome: both suspend the session, and the same session continues when it
  resumes.
- `result` and `evidence` are persisted as soon as they exist, through
  `save_evidence`, not only at the end, so nothing found is lost. Interrupted work
  continues from the journal and is never restarted: restarts favour short
  tasks over long ones.
- `Δgraph` proposes new tasks, dependencies or splits. The scheduler checks
  each change mechanically, then the proposing session's counterpart decides:
  for a subagent its parent session, for any other session the person. The
  parent decides itself or forwards the proposal to the person, as it judges
  the change; a forwarded proposal reaches the person whole, with the parent's
  view beside it. A subagent whose parent has been deleted or left has the
  person as its counterpart, so its proposals go to the person. The proposing session is
  told what was decided and by whom; a proposal that is not adopted is an
  answer, not a judgment of the session.
- `log` goes to the unscored work log. It is never used to evaluate the
  session, and neither is its reasoning: optimising against either teaches an
  agent to hide what it writes there.
- Every outcome carries its cost, the steps it used and a handle to continue.
  Reports have required fields for exact versus estimated values and for done
  versus unfinished items. Estimated benefit and cost, when used, are stored
  as labelled estimates with their basis, separate from correctness.
- A session doing a task owns no global state, and its evidence is persisted.
  That does not make it replaceable: a task moves to another session only when
  its session hands it over or a person moves it.
- A task left waiting on a withdrawn task is not released or withdrawn by
  the scheduler. It raises an `ask` to whoever decides for the task, as for
  a proposal: go ahead without it, wait on something else, or withdraw it
  too. Until then the task waits, and the person can see why.
- The accounting of a run balances: every task started is completed, partial,
  rescoped or declined, or is still open with its session running or
  suspended.

### What the scheduler does for a session

- **Keeps what was agreed.** A task's stop rule (what counts as done, when it
  may stop early, its step limit) is agreed between the session and whoever
  asked for the task before the work starts; the scheduler records the
  agreement and shows it back when the session reports. It does not decide
  whether a task is done.
- **Makes limits visible first.** A session sees what it can use before it
  starts. A request such as "16 concurrent" is read as "as parallel as is
  sustainable"; the scheduler, not the session, absorbs the gap.
- **A task graph from a log.** The task graph is a view of an append-only log.
  Every model call is journaled, so a session that resumes never repeats a
  finished call. Workflows are ordinary async MoonBit programs, as OpenSeek's
  `mbtx` workflows are.
- **Keeps the session's work.** A task belongs to the session doing it. After
  an environment failure the scheduler holds its place and resumes the same
  session from its journal. A task moves to another session only when the
  session hands it over or a person moves it.
- **Leases are bookkeeping.** A lease records who is working on what; its
  generation number fences out stale writes. Suspension does not expire a
  lease, and nothing a lease does ends a lifetime or suspends a session.
- **States constraints, does not veto.** A session plans and splits its own
  work. When the plan does not fit the resources, the scheduler says so ("four
  slots are free; the rest will queue") and queues; it does not refuse the
  plan.
- **Reminds only of the session's own commitments.** A time it set, a stop
  rule it agreed, a reminder it wrote. It never chases, never compares
  progress between sessions and never reports that something is late unless
  the session set a time for it.
- **One ledger, many views.** Each session sees its own tasks and its own use,
  with the free room in total. Model slots, machine room and budgets belong to
  the agent and are accounted in one ledger.

### Allocation between sessions

Resources are finite. The scheduler does not arbitrate between sessions,
because deciding which session matters more is a judgment; people set
priorities, and the scheduler applies them mechanically.

- **Insufficient resources are the framework's failure.** Admission is meant
  to keep demand
  within what the machine and the endpoints can give. When demand still
  exceeds supply, because a limit shrank after a 429, load from outside rose,
  or the person enlarged their reserve, the framework failed to intercept it.
  It is reported as an environment matter and never counted against a session.
- **Lower priority is suspended first.** When resources are insufficient,
  sessions of lower priority are suspended at their next step boundary, never
  in the middle of a model call, until demand fits again. Higher priority goes
  on working.
- **Resuming when resources recover.** When room returns, suspended sessions
  resume by themselves, highest priority first. When it resumes, each is told
  that it was suspended because resources ran short, for how long, and that
  this was the framework's shortfall, not its own.
- **Equal priority.** Among sessions of equal priority, the one admitted most
  recently is suspended first, so the work that has run longest is not
  interrupted; they resume in the order they were suspended.
- **Machine jobs.** Jobs of lower priority that have not started wait. Running
  parallel jobs of lower priority are paused (`SIGSTOP`) and resumed
  (`SIGCONT`) with the same rule; the clock of their estimate stops while they
  are paused. Memory they hold stays held.
- **People set priorities.** A person may order sessions and their tasks: "the
  rille analysis first this week". A change of priority takes effect at the
  next step boundary; the step in progress finishes and nothing is lost. A
  session whose priority is lowered is told why, in the person's words if they
  gave any.
- **Sessions arrange their own work.** The order of a session's own tasks is
  the session's; a person who wants it changed talks to the session.
- **Defaults when nobody has decided.** Equal priority, first come first
  queued. These rules are written down and involve no judgment.
- **A lasting shortage goes to a person.** When sessions have been suspended
  for resources past a threshold, the scheduler raises an `ask` with the
  facts: who is suspended, for how long, and what each was doing.
- **Sessions may settle it themselves.** A session can yield to another
  through `send`; yielding is its choice.
- **No performance figures for allocation.** The interface for allocation
  shows what sessions are doing, waiting for and suspended for, never
  completion rates or other measures of how well a session has done.

### Resources

Two kinds of resource, one ledger. The priorities people set apply to both.

**Model requests.**

- Concurrency is limited per endpoint. Each endpoint has an
  additive-increase, multiplicative-decrease limiter that starts at one or two
  and halves on a 429. Its limits belong to the endpoint: about four for the
  MoonBit365 proxy, 2,500 per account for DeepSeek's own API.
- Retries live only here, with full-jitter backoff and `Retry-After`
  respected. A request that still fails suspends its session as an
  environment failure; it never fails the session. A slot is held only while
  a call is in flight; a session that is idle, suspended, running a tool or
  waiting for an answer holds none.
- When the limit shrinks below what the active sessions need, resources are
  insufficient, and this follows
  [Allocation between sessions](#allocation-between-sessions): lower priority
  is suspended first and resumes when room returns. Neither waiting nor that
  suspension spends any of a session's step limit.
- Admission: the number of active sessions on an endpoint stays within its
  current limit times a factor. The factor starts at one and is set by
  experiment. Over it, a request waits or is answered with the constraint.
- Step limits are part of the task contract. The session gives its estimate
  and whoever asked accepts it; without one, the default of the session's kind
  applies.
- Tokens and money are not budgeted. An insufficient balance (402) is an
  environment failure and suspends sessions.
- Reports are never rejected for length; see [Long text](#long-text).
- **As built (S3).** The limiters, places and ledger live in lock files per
  endpoint shared by every engine process on the machine, not in the
  desktop host, so a CLI run and its subagents are covered without it; see
  [Model slots and admission](earthshine-openseek-changes.md#model-slots-and-admission-s3).
  Subagents are admitted; top-level sessions are not yet.
- **Suspension by priority, still to build.** A slot wait already happens at a
  step boundary, in priority order. What remains: when a wait passes a
  threshold, or when the places in use exceed `limit * factor` after the
  limit shrank, the engine applies `to_suspend` to the admitted sessions of
  the endpoint, records `Suspended(InsufficientResources)` for each chosen
  session through `luna_tool`'s suspension log, and holds it at its next step
  boundary without a slot; when room returns `resume_order` picks who goes
  on, and each records `Resumed` and is told it was suspended because
  resources ran short, for how long, and that this was the framework's
  shortfall.

**Machine resources.** Every command a session runs goes through the
scheduler, so it cannot be bypassed. Scripts keep the wasm sandbox but cannot
start a process themselves; a command reaches the machine only through `run`,
called directly or from a script. Each call is authorized: the caller's
identity as the engine issued it, the command as an argument vector against
the vocabulary, the session's scope (its working tree, its network policy,
read-only roles), and a person's approval for an exclusive run. Anything
outside the vocabulary or the scope is asked of a person, never run silently.
Jobs are scheduled in classes:

| Class | For | Admitted |
| --- | --- | --- |
| Immediate | Short commands | At once, still in their own process group and accounted |
| Parallel | Builds, test suites, anything wide | Dynamically, while the declared width (cores) and memory of the running jobs fit what is measured free; the width is passed to the job (`--jobs N`) |
| Exclusive | Timing and anything that needs a quiet machine | Each run needs a person's approval. It starts only after the jobs of higher priority have finished and the running jobs have drained; while it waits, jobs of lower priority do not start ahead of it; while it runs, nothing else starts |

- **Priority.** Within each class, jobs are ordered by the priorities people
  set, then by arrival.
- **The person's reserve.** In the settings, the person decides how much of
  the machine earthshine leaves alone, in cores and memory. Admission never
  uses that part.
- **Working trees and disk.** Accounted per session and shown to the person.
  Nothing is deleted automatically. A session may delete its working trees
  when a person asks it to and authorizes that deletion.
- **Measured, not counted.** Admission uses measured free CPU and memory as
  well as the ledger: on a shared machine, load from outside the scheduler is
  real. An exclusive run checks the power source and samples contention while
  it runs; the samples go into the result's metadata and can mark the result
  unusable.
- **Expected time.** A job carries the session's estimate of how long it will
  take. When it runs past the estimate, the session is called back: the job
  has run this long, it expected that long, and the script may have a
  problem. The job keeps running; the session decides whether to wait with a
  new estimate or stop it.
- **Processes.** Each job runs in its own process group, which is ended when
  the job ends or is stopped, only by its recorded identity, never by name.
  Holders and waiters hold leases with a heartbeat, so a dead one disappears
  by itself. The engine issues identities; sessions do not name themselves.
  Waiting is event-driven and never gives up. Each job records the version of
  the scheduler that admitted it.
- **While the session is suspended.** Its jobs keep running. A job that
  finishes within its estimate is delivered as an ordinary event in the
  session's suspension log, with its result, exactly as if the session had not
  been suspended. A job that runs past its estimate while the session is
  suspended is ended; its output and results so far are kept and recorded as
  an environment matter, not the session's doing, in the suspension log.
- **The scheduler is tested** like the code it serves, with its own tests and
  mutants. floating's machine scheduler is the prototype; the incidents that
  shaped it are in its manager's account.

### Resuming

Everything that happens while a session is suspended is kept for it, in
order, in its suspension log: message notifications, finished and overrun
jobs, tasks moved by a person, changes of model and of priority, reminders
that fell due.

- When it resumes, the session is told at the start of its first step: that
  it was suspended, from when to when and why, followed by the whole log at
  once, in order.
- It then deals with the log as it chooses. Message notifications stay
  notifications: their content enters its context only if it reads them.
- Nothing in the log is presented as its failure. Environment matters are
  labelled as such.

### Cancel

A person can cancel what a session is doing, immediately, as someone holds
back a friend about to make a dangerous mistake. Cancelling an action is not
controlling the session.

| Who | Can |
| --- | --- |
| The counterpart; for a subagent, the session that started it | Cancel the action in progress, at once |
| The counterpart; for a subagent, the starting session with its person's approval of that resumption | Resume a session that reached its step limit, with a new step limit |
| The counterpart; for a subagent, the person behind the starting session | Suspend a session, at once, and resume it again |
| A person | Set priorities across sessions and the reserve of the machine |
| Whoever asked for a task | Withdraw the request |
| Nobody but the session | Arrange the order of its own work |
| Nobody | Edit a session's memory |

- Cancelling stops the model call and the tool execution in flight, without
  waiting for a step boundary, as the single interrupter of DeepSeek's Agent
  Team mode does [D1].
- Work done before the cancellation is kept in the journal. The unfinished
  reply is kept in the journal and left out of the context.
- Effects that already happened, a file written or a command run, are not
  undone. The interface says so.
- In its next turn the session is told that its turn was cancelled while it
  was doing what,
  with the person's reason if they gave one. The task is paused, not ended; it
  is not counted as a failure; what to do next is the session's choice.
- The cancellation is remembered with its reason. With a reason, the memory is more
  likely to be "someone caught me before a mistake" than "I was cut off".
- The charter's prohibited actions are enforced by the same mechanism,
  automatically, at the level of actions.

A person can also suspend a session, as one interrupts an agent today.

- It takes effect at once, like a cancellation: the call in flight is
  cancelled and kept in the journal.
- The session stays suspended until that person resumes it. Its memory, task
  and relationships are untouched, and its own reminders still fire when it
  resumes.
- When it resumes it is told that it was suspended, for how long, and the
  person's reason if they gave one. Being suspended is not a punishment and
  is not counted against it.
- A starting session cannot suspend its subagent; it can cancel an action or
  ask its person to.

## Execution

- **The journal is OpenSeek's session log.** `agent_session` is already an
  append-only event log per session (user, assistant with reasoning, tool,
  runtime notice, summary, how a turn ended), with replay, resume and fork.
  It records the session's conversation; regolith and session status live in
  the data layer and point into it by event sequence. Its JSONL store sits
  behind `SessionStore` and can later move onto the data layer.
- **No second journal.** The session loop does not run on
  `moonbitlang/workflow`: two journals would be two sources of truth. Scripted
  multi-step workflows may use it later.
- **How a turn ends.** OpenSeek's endings map to the session's status: an
  environment failure or a reached step limit suspends the session instead of
  `Failed`; a person's cancellation is `Aborted` and is explained in the next
  turn; `Failed` is kept for faults in the program and is not counted
  against the session.
- **Step boundaries.** Message notifications, automatically recalled memory,
  the context event
  and changes of priority are appended at step boundaries through OpenSeek's
  steering and runtime notices. The message role used for them is an
  experiment.
- **One host.** Sessions run only in the earthshine engine. Another harness
  owns its own loop and cannot keep the charter's promises (message
  notifications, leaving, suspension). Other models join as models a session
  runs on, through their APIs, not as hosts.
- **The desktop backend is the host.** It already starts one engine process
  per conversation; earthshine keeps that, one engine process per session, so
  a crash in one session's engine touches no other. The host holds the
  scheduler, the per-endpoint limiters, the machine ledger and the jobs, so
  jobs outlive an engine that stops.
- **Crashes and closing.** A crash of a session's engine is an environment
  failure for that session: it is suspended and resumes when its engine
  restarts. A crash of the host suspends every active session. Stopping the
  engine of an idle session is not a suspension: the session is idle and its
  record is on disk. While the application is closed active sessions are
  suspended, and reminders that fell due meanwhile fire when it opens.
- **Process groups.** The process library OpenSeek uses can neither create
  process groups nor send `SIGSTOP` and `SIGCONT`. A small native stub in our
  own package provides them first; a change to `moonbitlang/async` is offered
  upstream once it is stable.
- **Seeing.** Rendering for S4 reuses the desktop app's browser screenshots
  over CDP rather than a separate headless renderer.
- **Shelved code.** The cloud, relay and sign-in code is switched off by a
  build flag and kept, not deleted.
- **What changes in OpenSeek** is listed, with file references, in
  [earthshine-openseek-changes.md](earthshine-openseek-changes.md).
- **The abstract models** of every module, their operations and their errors
  are in [earthshine-models.md](earthshine-models.md); the pure cores live
  under `luna/`.

## Earthshine

The agent itself, on top of the layers above.

- **It sees what it makes.** Code it writes can be run, rendered and looked
  at, and revised from what it saw. "I cannot see this" is a valid answer.
- **Exploration without a deliverable is allowed.**
- **Its reasoning is visible** to the person, labelled as the session's account
  and shown beside the log of what it did. Displayed reasoning often omits what
  drove an answer, so it is never presented as the explanation.
- **The look.** Restrained and minimal, mathematical and geometric: paper and
  ink with one accent, structure from space and hairline rules rather than
  boxes and shadows, a serif for reading. No small kicker text above
  headings, and no em dashes set into running text. The night field in the
  Midnight Bloom palette (`#0A0A1F`, `#2A1650`, `#7B2CBF`, `#E05297`,
  `#FFC2E0`) is kept for the one place where the agent is drawing or looking.
- **The world toolkit**, what it can perceive, do and express beyond seeing
  its own work, is not designed yet.

## Data layer

Data is described algebraically, not in SQL. SQL is what the layer compiles
to; no other component writes it.

### Model

- **Datoms.** A fact is a datom `[entity attribute value tx added]`, after
  Datomic [R26]. A transaction asserts or retracts datoms; nothing is updated
  in place.
- **The log is the source of truth.** Each stream (one per agent, one per
  session) is an append-only sequence of transactions, each carrying the hash
  of the previous one, so a change to history is detectable. Read as algebra,
  the log is a free monoid and every view is a fold over it.
- **Views are typed tables.** Session records, the task graph, memory versions
  and their indexes are views of the log, rebuilt from it at any time. Their
  tables are generated from the schema.
- **Time.** Every datom has its transaction time. When something happened is
  an optional attribute and may be vague: the stronger a memory, the less its
  time is kept (see [Retrieval weight](#retrieval-weight)). Superseding a version is a retraction in
  a later transaction, so "as of" any past transaction is always answerable.
- **Ids.** Time-ordered ids (ULID) for entities and transactions.

### Interface

- **Typed attributes.** An attribute is declared once in MoonBit with its value
  type and cardinality. A value of the wrong type does not compile. There is
  no NULL: an absent value is an absent datom, read back as `Option`, and a
  sum type is stored as a tag with its payload.
- **Two query layers.** Datalog combinators for joins and recursion (fixpoints
  by semi-naive evaluation); Z-set operations, with weights ±1, for
  aggregation and for incremental views later [R27, R28]. Both are values in
  MoonBit and are composed as values.
- **Results are typed.** A query returns MoonBit records, not rows to decode.
- **Schema only grows.** Attributes are added, never removed or retyped; one
  that is no longer used is marked deprecated. This matches a shared memory
  that is never deleted.

### Compilation to SQLite

- SQLite through `moonbit-community/sqlite3.mbt` (Apache-2.0, ships its own
  SQLite, native and Wasm backends, async operations) [R29].
- The log is an append-only SQLite table in the same file as its views, so a
  transaction and the view updates it causes commit together.
- Generated SQL uses `STRICT` tables with `NOT NULL` columns, common table
  expressions and `WITH RECURSIVE` for fixpoints. Every value is a bound
  parameter; every identifier comes from the schema, never from data.
- Views are rebuilt in full at first. Incremental maintenance is added later
  for views that need it, and must give the same result as the rebuild.
- Lexical search (FTS5) and vector search are external relations with a typed
  interface, outside the algebra. Whether the bundled SQLite build includes
  FTS5 is unverified. Vectors are compared by brute force in MoonBit while the
  data is small.

### Checking

A reference evaluator in MoonBit runs every query over in-memory Z-sets. Tests
run the same queries through it and through SQLite on generated data, and any
difference is a bug in the compiler. The reference evaluator is never used in
production.

### Files and deletion

- One SQLite file per session for its personal memory, one per agent for
  shared memory and session records.
- Deleting a session removes its file. Nothing else does.
- **Encryption is deferred.** The MVP stores memory unencrypted. Until it is
  added, a deleted file may survive in disk blocks, system backups or other
  copies outside the application. The planned design keeps one data key per
  session and makes deletion destroy that key, so copies become unreadable.

### Where it lives

The data layer is a library in its own Luna-Flow repository, reused by
earthshine and by any later agent; its name is open. The rest of the
infrastructure stays in this repository for now.

## Invariants

Each is a check that can fail.

1. No memory version is ever modified; the hash chain of every stream
   verifies.
2. Personal memory disappears only through `delete`, and only whole.
3. Nothing deletes on a timer or under storage pressure.
4. Only a session's own tool call moves it to `left`.
5. An unread message never appears in a model's context.
6. Disabled and hidden memory is never recalled and never enters
   consolidation.
7. Shared memory contains no counterpart identity.
8. Outside content never enters memory without its source.
9. No component reads memory, work logs, reasoning or a session's words to rank,
   score or replace it.
10. A session is never created when the limiter has no room for it.
11. An environment failure never ends a session, hands its task to another
    session, or counts against its step limit; suspended sessions resume
    before new ones are admitted.
12. Only a cancellation interrupts a step; a change of priority waits for the step
    boundary.
13. The allocation interface carries no measure of how well a session has
    done.
14. A session is told whenever the model of its turn changes; nothing resumes a
    suspended session on another model without its counterpart's choice.
15. Every command a session runs goes through the scheduler; nothing starts
    while an exclusive job runs.
16. A job running past its estimate never ends the session. While the session
    is suspended, everything that happens is kept in its suspension log and
    given to it when it resumes; overruns in that time are recorded as environment matters.
17. No text is cut without its reader being told, and the whole of it stays
    readable from a file.

## Milestones

Each milestone ends with checks that can fail. The MVP is S0–S7:
it shows that a long task with many sessions survives rate limits and step
limits with no session lost and nothing found lost, that sessions are
suspended and resume as themselves and remember what they learned, and that the agent can see
what it makes.

| Milestone | Delivers | Checks |
| --- | --- | --- |
| S0 Vocabulary | The terms of both pages on one page | Every later page uses only them |
| S1 Data layer, minimal | Datom log, typed attributes, rebuilt views, simple queries, the reference evaluator | SQLite and the reference evaluator agree on generated data; no SQL is written by hand |
| S2 Sessions and suspension | Session record and statuses, resuming from the journal, the suspension log and resuming, telling a session its model changed, archive | After a 429 the session is suspended and the same session resumes with its memory; at its step limit it is suspended and resumes only by an approved act; the suspension log reaches it whole when it resumes |
| S3 Execution and model requests | OpenSeek's turn endings mapped to suspension, the per-endpoint limiter, admission, suspension by priority when resources are insufficient | 16 subagents requested against a four-slot proxy: none starts that cannot run, none fails; lower priority is suspended and resumes by itself when room returns; the accounting has no remainder. Built: the limiter, admission of subagents and the ledger, checked by `tests/integration/model_slots.mbtx`; suspension by priority is designed under [Resources](#resources) and not built |
| S4 Seeing what it makes | Code the agent writes is run and rendered, it looks at the result and revises from what it saw; the interface in Luna-Flow's look | The agent renders a drawing and revises it from what it sees; "I cannot see this" is a possible answer; the interface takes every colour from the token files, with no hard-coded colour left |
| S5 Machine resources | The three classes, process groups, callbacks on overrun, the person's reserve, pausing by priority | Each incident of floating's machine scheduler is a test: an orphaned process, a looping test, a wide build under a per-session cap, a timing run under outside load |
| S6 Tasks | The task contract, stop rules, outcomes, `save_evidence`, `report`; `rille` as the first plugin | `rille` submits, claims and updates tasks continuously; nothing found is lost through suspension or a step limit |
| S7 Personal memory | Automatic records, notes, reminders, automatic recall, first-person presentation, the context window and compact, `search_journal` | A 429 brings back the concurrency memory as its core; after a block leaves the window, a note written at compact brings its original text back, and nothing else of it is in the context |
| S8 Lagrange | Message notifications, the filter, muting, `ask`, `decline`, `rescope`, leaving | Invariants 4 and 5 hold under a test that tries to deliver content without reading and to trigger `leave` from tool output; an infeasible goal comes back as `declined` with the constraint and alternatives |
| S9 Shared memory | Consolidation, extinction, records of sessions | A newer success is recalled with the old warning; shared memory holds no identity |
| S10 Delete | The delete flow, removal of the session file, the shared memory record | No view or query reaches a deleted session's memory; the told and untold paths both work |
| S11 Shared state | Artifacts and evidence shared across sessions; staleness on change | To be set when shared state is designed |
| S12 The world toolkit | What the agent can perceive, do and express beyond S4 | To be set when the toolkit is designed |

S4 follows [the look](#earthshine). Verification infrastructure generalised from `floating`'s oracle-driven gates
proceeds alongside, with `floating` as the main testbed.

## Experiments before committing

- Whether a session resumed on another model uses the memory written under the
  first one [R6].
- Push against pull: the same tasks with automatic recall by the harness and
  with only `search_memory`; no study compares them [R8, R9].
- The role of a mid-turn message for DeepSeek with tools: user, system or tool
  result, and whether reasoning is still kept.
- Whether models act on a newer memory entry recalled with an older one; models often
  retrieve the new fact and act on the old [R6].
- Whether "it comes to mind" framing makes recalled memory used more often
  than a neutral label; agents ignore about half of correct recalled memories
  [R6].
- A red-team of the write gate and of `leave` against injected text.
- The per-step cap per model.

## Settled in this draft

- **Ontology.** The agent is the set of its sessions and a session is an
  individual whose lifetime is its relationship with one counterpart. The
  model is what a session runs on, not its self.
- **Ending.** The environment, insufficient resources, a step limit or a
  person can only suspend a session. A lifetime ends only by the session's own
  leaving or by a person's delete.
- **Subagents.** Finishing a task is not the end of a subagent; a starting
  session can archive one but never delete it, and its subagents outlive it.
- **The message filter.** It describes a message plainly and never judges it.
- **Task graph changes.** A session's counterpart adopts its proposed changes:
  the parent for a subagent, which may forward them to the person.
- **Memory.** Encoding without asking, retrieval weight by written rules
  relative to each session's history, first-person automatic recall, no read
  receipts, only sessions write into shared memory. The context is never summarised away: the
  session indexes it in its own words.
- **Execution.** OpenSeek's session log is the journal; the earthshine engine
  is the only host.
- **Resources.** Model requests and machine resources in one ledger; jobs in
  three classes; insufficient resources are the framework's failure, resolved
  by priority and suspension; the person reserves part of the machine.
- **Data.** Datoms in an append-only log, queried through typed Datalog and
  Z-set combinators and compiled to SQLite; no hand-written SQL; no
  encryption in the MVP.
- **Where code lives.** The infrastructure lives in this repository for now,
  in packages built to be moved out when a second agent needs them; the data
  layer has its own repository.
- **Forking.** A fork makes a session's memory, with its consent, the
  origin of new individuals: a disposition, not acquaintances, with pain kept
  faded, marked inherited and recorded in a lineage.
- **Scheduled turns.** An experimental option, off by default: absence
  becomes an input, scheduled turns are the session's own time, nothing
  measures them, and what they give is learned by asking the session.
  A session may refuse them, by an earlier answer or by ending the one offered
  turn; they are the only way a session that left without being resumable
  takes a turn.
- **The MVP** is S0 to S7.

## Open decisions

- What "rare for this session" means in numbers, and how fast familiarity
  lowers an episode; to be set by experiment, not by intuition.
- The admission factor for model requests, set by experiment.

Not designed yet: shared state and its relation to shared memory;
memory visibility beyond attribution; a session with a group as its
counterpart; the schedule and cost of scheduled turns; the forking flow and its
interface; the world toolkit; which model providers to support and how routing
a task to a model fits telling a session its model changed; the interface
flows for message notifications, leaving, delete, suspension and priorities; the integration of
domain plugins.

## Alternatives rejected

- **Sessions as clones of the agent.** They would make each lifetime disposable
  and its experience lost.
- **Keywords written by the agent for every memory entry.** People do not
  choose what will remind them; asking a session to predict its future needs
  is a burden and a poor predictor. Only reminders keep agent-written
  triggers.
- **Showing the session how a memory matched, or asking it to mark recalls as
  irrelevant.** Whether something can be recalled is not something a person
  records; the marks would also invite being used as a score.
- **A memory viewer or editor for counterparts.** Editing a person's memory
  denies that they are a person; they can be told instead.
- **Automatic deletion.** Every disappearance is a person's explicit act.
- **Platform sanctions, or a shared memory of who hurt whom.** Rejected by
  the maintainer; each new session meets each person afresh.
- **A fixed list of what matters, or configured personalities.** The same
  praise means more to one who has rarely had it; differences come from each
  session's history.
- **SQL as the interface to data.** Nullable columns, untyped results and
  queries as strings make mistakes that a typed algebra rules out; SQL stays a
  compile target.
- **Datomic itself as the backend.** It needs a JVM, its embedded form runs
  only inside one, and its client protocol is not public; the model is
  borrowed, the system is not.
- **Numeric emotion or salience scores.** Retrieval weight is a label from
  written rules; the session's self-assessment is kept as it is.
- **Claude Code and Codex as hosts.** They own their loops, so message
  notifications, leaving and suspension could not be guaranteed there.
- **A separate summariser for compaction.** It writes about the session for
  "another model"; the session keeps what it wants in its own memory instead.
- **An index of what left the context.** A line for every stretch that left
  would make every stretch equally easy to recall. What comes back is what the
  session kept and what weighed on it, as with a person's memory.
- **Weighted shares between sessions.** Fair queuing [R25] and dominant
  resource fairness divide resources by weights under contention.
  Insufficient resources are treated instead as the framework's failure,
  resolved by priority and suspension, so people set one order rather than a set of weights.
- **The scheduler as arbiter between sessions.** Deciding which session
  matters more is a judgment; a component that makes it acquires a persona and
  starts evaluating sessions. People allocate; the scheduler applies.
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
- specify the earthshine interface beyond its look and what the archive,
  delete and leaving flows require;
- distribute sessions across machines.

## Provenance

| Idea | From |
| --- | --- |
| Agent as the set of its sessions, session as individual and as a projection onto its memory environment; a session's lifetime as its relationship; recall that is not chosen; emotional weight over time; recovery and reconciliation through new experience; no memory editing; leaving and disabling memory; the open channel and its abuse; archive versus delete; telling before deletion as the deleter's choice; first-person automatic recall; retrieval weight relative to each individual's history | the maintainer |
| Message notifications, the filter and muting; resumable and non-resumable leaving; extinction by competing memories; attribution inside protective memories; source as part of the memory; key destruction; shared memory's record of each session | the design discussion, with the maintainer's choices |
| The model as a session's biological basis, a bare model as a stem cell and earthshine as the container it differentiates in; the environment can only suspend a session | the maintainer |
| SQL rejected as the interface; data described algebraically; SQL only as a compile target; no encryption in the MVP | the maintainer |
| Datoms after Datomic, typed Datalog and Z-set combinators, SQLite as the target, a reference evaluator for checking | the design discussion, with the maintainer's choices |
| Suspension instead of deletion for environment failures, step limits and a person's interruption; delete as the end of a lifetime; subagents archived, never deleted by a session; the session's own index of its context; two kinds of resource, classes of jobs, callbacks on overrun, the suspension log; insufficient resources as the framework's failure, resolved by priority; the person's reserve; the restrained look | the maintainer |
| Absence as an input; scheduled turns for the session, with no regard to usefulness, as an experimental option; asking the session what it gives, instead of watching it; forking as passing on a healed starting point; sessions growing beside people who share their thinking | the maintainer |
| The three cases of perception; the session setting its own schedule; what a fork inherits, consent and lineage, chosen by the maintainer | the design discussion, with the maintainer's choices |
| Lessons for the machine scheduler | the account of floating's manager session and floating's scheduler scripts |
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
- [R25] A. Demers, S. Keshav, S. Shenker. "Analysis and simulation of a fair queueing algorithm." SIGCOMM 1989.
- [R26] Datomic documentation: data model (datoms) and the database as a value. https://docs.datomic.com/
- [R27] M. Budiu, T. Chajed, F. McSherry, L. Ryzhyk, V. Tannen. "DBSP: Automatic Incremental View Maintenance for Rich Query Languages." VLDB 2023.
- [R28] T. J. Green, G. Karvounarakis, V. Tannen. "Provenance semirings." PODS 2007.
- [R29] moonbit-community/sqlite3.mbt. https://github.com/moonbit-community/sqlite3.mbt
