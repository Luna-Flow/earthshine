# Matching cues to stored memories: strategies, thresholds, ranking, dedupe and limits

Scope: how agent memory systems and cognitive architectures decide which stored memory matches the current situation. This feeds the design of the regolith matcher: exact or lexical first, thresholded semantic fallback, at most one wake per memory per task, and a per-step cap on wakes.
Research date: 2026-12-04. All sources were fetched in this session unless marked "(not fetched this session)".

## Q1. Lexical vs dense vs hybrid retrieval: what do the named systems actually do?

### Takeaway
Most LLM memory systems use dense cosine top-k only (Generative Agents, A-MEM, Mem0 core). Zep/Graphiti is the one published system with real hybrid search: BM25, cosine and graph BFS, fused by RRF, MMR or a cross-encoder. On MemoryAgentBench, plain BM25 ties the best structured RAG method overall and beats most dense embedders. Lexical matching is therefore a strong first stage, not a weak baseline.

### Cited Findings
**Generative Agents (Park et al. 2023, arXiv:2304.03442)**
- Retrieval score = α_rec·recency + α_imp·importance + α_rel·relevance, each min-max normalized to [0,1], with all α = 1 — [arXiv 2304.03442](https://arxiv.org/html/2304.03442)
- Recency is exponential decay with factor 0.995 per sandbox game hour since the memory was last retrieved. Retrieval therefore refreshes recency, much like ACT-R's base-level rehearsal — [arXiv 2304.03442](https://arxiv.org/html/2304.03442)
- Importance is a 1–10 integer the LLM assigns once, at write time. Relevance is cosine similarity between the memory embedding and the query embedding — [arXiv 2304.03442](https://arxiv.org/html/2304.03442)
- There is no fixed k: the top-ranked memories that fit in the context window are included. No threshold is applied. Reflection fires when the summed importance of recent events exceeds 150 — [arXiv 2304.03442](https://arxiv.org/html/2304.03442)
- The ablations cover memory types, not the retrieval components. The paper's qualitative failures include agents not recalling relevant events — [arXiv 2304.03442](https://arxiv.org/html/2304.03442)

**A-MEM (arXiv:2502.12110)**
- Each note stores content, timestamp, LLM keywords, tags, context and an embedding. The embedding covers the concatenation of content, keywords, tags and context, so the LLM-written descriptors become part of the match key — [arXiv 2502.12110](https://arxiv.org/html/2502.12110)
- At query time: cosine top-k over all notes, plus notes linked to the hits. The default k is 10, but the appendix uses 40–50 for GPT models on several categories. Embedder: all-MiniLM-L6-v2 — [arXiv 2502.12110](https://arxiv.org/html/2502.12110)
- k ablation over 10–50: performance rises with k, then plateaus or drops slightly (figure only) — [arXiv 2502.12110](https://arxiv.org/html/2502.12110)

**Mem0 (arXiv:2504.19413) and current docs**
- On write, each candidate fact retrieves the top s = 10 similar memories by embedding. An LLM tool call then picks ADD, UPDATE, DELETE or NOOP. The paper gives no numeric similarity threshold — [arXiv 2504.19413](https://arxiv.org/html/2504.19413)
- Mem0g (graph): entity nodes are merged when embedding similarity exceeds a threshold t, whose value is not published. Query-time retrieval is either entity-centric (match entities, then expand the subgraph) or semantic-triplet (embed the query, keep triplets above a "configurable relevance threshold") — [arXiv 2504.19413](https://arxiv.org/html/2504.19413)
- Current docs: `threshold` is a per-request minimum similarity and `top_k` sets the count. `rerank` defaults to False. OSS scoring combines semantic similarity with "optional keyword and entity signals", and `explain=True` shows a normalized BM25 score and an entity boost — [Mem0 docs: search](https://docs.mem0.ai/core-concepts/memory-operations/search)

**Zep / Graphiti (arXiv:2501.13956)**
- Retrieval is a three-step pipeline, f(α) = χ(ρ(φ(α))): search, rerank, then build the context string — [arXiv 2501.13956](https://arxiv.org/html/2501.13956)
- Search functions: cosine over the edge fact, node name and community name; Okapi BM25 via Neo4j Lucene; and BFS n hops out from seed nodes such as recent episodes — [arXiv 2501.13956](https://arxiv.org/html/2501.13956)
- Rerankers: RRF; MMR; episode-mentions (favours facts mentioned often); node distance from a centroid node; and an LLM cross-encoder, described as the most expensive — [arXiv 2501.13956](https://arxiv.org/html/2501.13956)
- Experiments retrieve the top 20 edges and nodes per section 4, but the DMR subsection says top 10. The paper does not explain the inconsistency — [arXiv 2501.13956](https://arxiv.org/html/2501.13956)

**Reciprocal Rank Fusion**
- RRF score(d) = Σ 1/(k + rank_r(d)) with k = 60 in the original paper — [Cormack, Clarke & Büttcher, SIGIR 2009](https://plg.uwaterloo.ca/~gvcormac/cormacksigir09-rrf.pdf) (not fetched this session)

**MemoryAgentBench (arXiv:2507.05257)**
- Overall RAG scores: HippoRAG-v2 41.6 and BM25 41.5, then Qwen3-Embedding 38.2. Long-context GPT-5-mini scores 60.6 — [arXiv 2507.05257](https://arxiv.org/html/2507.05257)
- Accurate Retrieval: HippoRAG-v2 65.1 and BM25 60.5, against Contriever 33.9 and Text-Embed-3-Large 54.6. Here BM25 beats every dense embedder tested — [arXiv 2507.05257](https://arxiv.org/html/2507.05257)
- Commercial memories (Mem0, Cognee, MemGPT, MIRIX) score only 10–16 on Selective Forgetting, against 25.5 for BM25 — [arXiv 2507.05257](https://arxiv.org/html/2507.05257)

### Inferences
- For regolith's distinctive cues (exact names, paths, error texts), the evidence supports a lexical or exact first stage. BM25 is competitive with or better than dense embedders on accurate-retrieval tasks, and dense models such as Contriever can be much weaker.
- Generative Agents and A-MEM have no "nothing relevant" path: they always return top-k. Only Mem0's threshold parameter and Mem0g's relevance threshold abstain explicitly, and neither publishes a value.
- A-MEM enriches the key with LLM-written keywords and tags at write time. This is close to regolith's writer-authored cues and is consistent with LongMemEval's key-expansion gain (see Q4).

### Gaps
- Letta/MemGPT and LangMem: I did not fetch their source this session. Letta's archival search is understood to be embedding-based and its conversation search text-based, but parameters and thresholds are unverified. LangMem's store search defaults are also unverified.
- MemoryBank (arXiv:2305.10250): not fetched. Its Ebbinghaus-style forgetting and FAISS retrieval details are unverified here.
- No system publishes a calibrated default similarity threshold value.

## Q2. Thresholds and abstention: "nothing relevant" vs top-k anyway

### Takeaway
Research systems rarely abstain at the retrieval stage. They return top-k and leave relevance to the reader LLM. Where thresholds exist (Mem0, Mem0g), the values are unpublished. The available evidence says raw cosine thresholds transfer poorly across models and query types, and separate answerable from unanswerable queries only moderately. Calibrate on labelled negatives, or threshold a reranker score instead.

### Cited Findings
- Mem0 exposes `threshold` as a per-request minimum similarity, with no default given in the docs — [Mem0 docs](https://docs.mem0.ai/core-concepts/memory-operations/search)
- Mem0g returns triplets above a "configurable relevance threshold"; the value is not reported — [arXiv 2504.19413](https://arxiv.org/html/2504.19413)
- Soar epmem has explicit failure: if no episode satisfies the cue and modifiers, the result is `^result.failure`. Any episode sharing at least one leaf cue element is a candidate, so failure means zero overlap, not low similarity — [Soar manual ch. 7](https://soar.eecs.umich.edu/soar_manual/07_EpisodicMemory/)
- ACT-R fails a retrieval when the best chunk's activation is below the threshold τ. The failure takes time F·e^(−τ) — [Dimov, CogSci, escholarship](https://escholarship.org/content/qt5gt2v46c/qt5gt2v46c.pdf)
- Absolute-magnitude score thresholds, as used by LangChain and LlamaIndex, lose calibration on reasoning-heavy queries — [arXiv 2609.15578](https://arxiv.org/pdf/2609.15578) (abstract-level via search; not read in full)
- Practitioner measurement: top-1 cosine separates unanswerable from answerable queries with AUC 0.753. Separation fails or inverts when the unanswerable query is adjacent to the corpus — [DEV Community](https://dev.to/gde03/relevance-is-not-answerability-six-signals-and-none-of-them-beat-plain-cosine-2f14) (blog, not peer-reviewed)
- Conformal abstention calibrates a match threshold with guarantees from a small labelled set — [arXiv 2405.01563](https://arxiv.org/pdf/2405.01563)
- LongMemEval includes 30 abstention questions (false premise; the correct answer is "I don't know"). Abstention is tested at the answer level, not the retrieval level — [arXiv 2410.10813](https://arxiv.org/html/2410.10813)

### Inferences
- For regolith, the exact or lexical stage has a natural abstention criterion: no cue occurs in the situation. This mirrors Soar's "at least one leaf cue" candidate rule.
- The semantic fallback needs a threshold, but the evidence says that threshold depends on the embedding model and must be re-calibrated whenever the embedder changes. A fixed constant in code, without a calibration set, is the weakest option.
- An adjacent but wrong memory (for example, a similar error text from a different library) is exactly the case where cosine thresholds fail. This argues for keeping the semantic fallback narrow and marked as lower-confidence.

### Gaps
- No peer-reviewed measurement of threshold calibration specifically for agent memory (rather than document RAG) was found.

## Q3. Dedupe and limits: avoiding repeated injection, capping per turn

### Takeaway
LLM memory systems dedupe at write time (Mem0 NOOP, Graphiti LLM entity and edge resolution, A-MEM evolution or merge). None of the systems I checked documents read-time "already injected this task" suppression. The closest mechanisms are in cognitive architectures: ACT-R declarative finsts (default 4 chunks, 3.0 s span) and Soar's `prohibit` modifier. Injection caps are top-k (10–20 typical) or "what fits in context".

### Cited Findings
- Mem0 write-time dedupe: NOOP when the fact already exists, UPDATE only if the new fact carries more information — [arXiv 2504.19413](https://arxiv.org/html/2504.19413)
- Graphiti entity resolution: extract entities from the current message plus the 4 previous ones, embed the name (1024-d), run cosine plus full-text candidate search, then an LLM decides whether the entity is a duplicate. Edge dedupe runs hybrid search limited to edges between the same entity pair, then an LLM check — [arXiv 2501.13956](https://arxiv.org/html/2501.13956)
- Graphiti's MMR reranker gives diversity within a single result set — [arXiv 2501.13956](https://arxiv.org/html/2501.13956)
- ACT-R declarative finsts mark recently retrieved chunks so a request can exclude them. The default count is 4 and the default span is 3.0 s — [ACT-R docs via search; teaparty ACT-R notes](https://dlewissandy.github.io/teaparty/research/act-r/); [act-r-users 2002 post on why four](https://mailman.srv.cs.cmu.edu/pipermail/act-r-users/2002-January/000086.html). The `:recently-retrieved` request flag default was not confirmed.
- Soar epmem `prohibit`: a cue may list episode times that must not be returned, and several prohibits are allowed. This lets the agent iterate past already-seen episodes — [Soar manual ch. 7](https://soar.eecs.umich.edu/soar_manual/07_EpisodicMemory/)
- Caps in practice:
  - Mem0 retrieves 10 candidates on write. The best RAG baseline on LoCoMo was k = 2 with 256-token chunks — [arXiv 2504.19413](https://arxiv.org/html/2504.19413)
  - Zep injects about 1.6k tokens on LongMemEval versus 115k for full context — [arXiv 2501.13956](https://arxiv.org/html/2501.13956)
  - MemoryAgentBench uses top-k 10 by default; smaller chunks help accurate retrieval but hurt long-range understanding — [arXiv 2507.05257](https://arxiv.org/html/2507.05257)
  - MemoCoder caps at 10 examples, a value its authors chose by manual trade-off — [arXiv 2507.18812](https://arxiv.org/html/2507.18812v1)
- Injected memory tokens per answer on LoCoMo: Mem0 1,764; Mem0g 3,616; Zep 3,911; A-Mem 2,520; LangMem 127; full context 26,031 — [arXiv 2504.19413](https://arxiv.org/html/2504.19413)
- Weaker readers degrade with more context: Llama 3.1 8B drops sharply beyond about 3k retrieved tokens, while GPT-4o keeps improving past 20k — [arXiv 2410.10813](https://arxiv.org/html/2410.10813)

### Inferences
- Regolith's "wake at most once per task" is a task-scoped finst with unbounded span and unbounded count. ACT-R's finsts are small and expire, so a memory can be retrieved again after 3 s. Whether a memory should re-wake after a long gap within a task is a real design choice; ACT-R says yes.
- The per-step wake cap has precedent in top-k values of 10–20, but those are per query in QA settings. The LongMemEval reader-capacity result suggests the cap should depend on the reader model.
- MMR-style diversity (Graphiti) addresses a different problem from regolith's dedupe: near-duplicates within one step, as opposed to repeats across steps.

### Gaps
- I found no published system or measurement for cross-turn injection suppression in LLM agents.
- Letta's and LangMem's per-turn caps are unverified (not fetched).

## Q4. Cue-based retrieval in cognitive architectures and the mapping to agent memory

### Takeaway
Soar epmem is nearest-neighbour partial matching over cue features. Its score is a weighted sum of matched-feature count (cardinality) and the matched features' working-memory activation, ties go to the most recent episode, and a structural graph match runs only on perfect surface matches. ACT-R retrieves the single highest-activation chunk above the threshold τ. Activation sums base-level (frequency and recency, power-law decay), spreading activation from the current context (weakened by fan), a partial-match penalty and noise. Both map well onto "cue overlap first, recency to break ties, explicit failure".

### Cited Findings
**Soar episodic memory**
- Retrieval is conceptually nearest-neighbour. Candidates are episodes containing at least one leaf cue WME — [Soar manual ch. 7](https://soar.eecs.umich.edu/soar_manual/07_EpisodicMemory/)
- Match score = balance × cardinality + (1 − balance) × activation. Cardinality is the number of matched leaf WMEs; activation is the sum of their activations. Both are negated for `neg-query` — [Soar manual ch. 7](https://soar.eecs.umich.edu/soar_manual/07_EpisodicMemory/)
- With `graph-match` on, perfect surface matches are checked for structural unification. The most recent structural match wins; otherwise the most recent candidate with the maximal score wins — [Soar manual ch. 7](https://soar.eecs.umich.edu/soar_manual/07_EpisodicMemory/)
- Modifiers `before`, `after` and `prohibit` add temporal and exclusion constraints. A `failure` result is returned when nothing matches — [Soar manual ch. 7](https://soar.eecs.umich.edu/soar_manual/07_EpisodicMemory/)
- Using cue-WME activation as feature weighting improved retrieval in some tasks (Nuxoll's initial evidence, cited in the manual) — [Soar manual ch. 7](https://soar.eecs.umich.edu/soar_manual/07_EpisodicMemory/)
- Primary papers on efficient implementation and scaling: Derbinsky & Laird 2009 (efficient epmem, as cited in Gorski & Laird) — [Gorski & Laird 2010](https://s3.amazonaws.com/www.nicholasgorski.com/papers/GorskiLaird_CogSysRes10.pdf); Derbinsky, Li & Laird, AAMAS 2012 — [AAMAS 2012](https://ifmas.csc.liv.ac.uk/Proceedings/aamas2012/papers/Z6_3.pdf); Nuxoll & Laird 2012, Cognitive Systems Research — [ScienceDirect PDF](https://web.eecs.umich.edu/~soar/sitemaker/docs/pubs/1-s2.0-S1389041711000428-main.pdf). These were found by search; their internals were not read in full.

**ACT-R declarative memory**
- Base-level activation B_i = ln(Σ_k t_k^(−d)), with power-law decay d (the `:bll` parameter) — [arXiv 2410.18055](https://arxiv.org/pdf/2410.18055)
- Retrieval latency is F·e^(−A_i). Below the threshold τ, retrieval fails after F·e^(−τ) — [escholarship](https://escholarship.org/content/qt5gt2v46c/qt5gt2v46c.pdf); [arXiv 1703.04677](https://arxiv.org/pdf/1703.04677)
- Spreading activation comes from buffer contents to chunks sharing their values. Associative strength falls as the source's fan grows (the fan effect) — [PMC3259266](https://pmc.ncbi.nlm.nih.gov/articles/PMC3259266)
- Partial matching makes every chunk a candidate, with a mismatch penalty. It is ACT-R's account of commission errors, i.e. retrieving an associatively related wrong item — [Anderson, Reder & Lebiere 1996](https://www.cmu.edu/dietrich/psychology/memorylab/publications/96_jra_lmr_cl.pdf); [Lebiere, Anderson & Reder 1994](https://www.cmu.edu/dietrich/psychology/memorylab/publications/94_cl_jra_lmr.pdf); [act-r-users 2013](https://mailman.srv.cs.cmu.edu/pipermail/act-r-users/2013-April/002240.html)
- Gaussian activation noise makes retrieval probabilistic near the threshold — [Lebiere, Anderson & Reder 1994](https://www.cmu.edu/dietrich/psychology/memorylab/publications/94_cl_jra_lmr.pdf)
- Comparison of ACT-R and Soar memory mechanisms — [arXiv 2201.09305](https://arxiv.org/pdf/2201.09305)

### Inferences (mapping to regolith)
- Exact cue hit ↔ Soar leaf-WME match and cardinality. A memory with more cue hits should outrank one with fewer, with recency as the tie-break, as in Soar.
- Semantic fallback ↔ ACT-R partial matching. ACT-R treats partial matching as the source of errors of commission, so fallback wakes deserve a lower-confidence label.
- Fan effect ↔ IDF in BM25. A cue shared by many memories (a common path such as `src/`) should count for less. This argues for weighting cues by how many memories carry them.
- Retrieval threshold ↔ explicit "no memory wakes" outcome. ACT-R and Soar both make failure a first-class result.
- Finsts and `prohibit` ↔ the once-per-task wake rule.

### Gaps
- Default values for ACT-R `:rt`, `:bll` and `:lf` are commonly given as −1 (or 0), 0.5 and 1.0, but the reference manual timed out (http://act-r.psy.cmu.edu/actr7.x/reference-manual.pdf), so these are unverified. The sources conflict: one third-party page gives a default `:rt` of 0, and tutorial models use 0 to −2.
- Soar's default `balance` and `graph-match` values are not stated on the manual page.
- Anderson et al. 2004 ("An integrated theory of the mind") was not fetched.

## Q5. Benchmarks: which matching strategies win, and on what?

### Takeaway
No single strategy dominates. On LoCoMo, extracted-fact memories with dense retrieval (Mem0) beat raw RAG but still trail full context (66.9 vs 72.9 J). On LongMemEval, fact-augmented keys and time-aware filtering give consistent recall gains, and Zep's hybrid graph retrieval beats full context while using about 1/70 of the tokens. On MemoryAgentBench, BM25 matches the best structured RAG, and long-context models win most competencies.

### Cited Findings
- LoCoMo overall J: full context 72.90; Mem0g 68.44; Mem0 66.88; Zep 65.99; best RAG 60.97 (k = 2, 256-token chunks); LangMem 58.10; OpenAI 52.90; A-Mem 48.38 — [arXiv 2504.19413](https://arxiv.org/html/2504.19413) (Mem0's own evaluation, so a vendor benchmark)
- Search latency p50: Mem0 0.148 s, Zep 0.513 s, LangMem 17.99 s — [arXiv 2504.19413](https://arxiv.org/html/2504.19413)
- LongMemEval key design:
  - Key = value + extracted facts raises Recall@5 from 0.582 to 0.644 for rounds (LongMemEval_M), an average +9.4% recall and +5.4% accuracy across models — [arXiv 2410.10813](https://arxiv.org/html/2410.10813)
  - Replacing the value with summaries or facts hurts; the facts must be added to the key, not substituted for it — [arXiv 2410.10813](https://arxiv.org/html/2410.10813)
  - Time-aware query expansion gives +11.3% recall on temporal questions for rounds, but needs a strong LLM — [arXiv 2410.10813](https://arxiv.org/html/2410.10813)
- LongMemEval with Zep vs full context:
  - gpt-4o scores 71.2% vs 60.2% at 2.58 s vs 28.9 s, with 1.6k vs 115k tokens — [arXiv 2501.13956](https://arxiv.org/html/2501.13956)
  - Zep loses on single-session-assistant questions (94.6% → 80.4% with gpt-4o) — [arXiv 2501.13956](https://arxiv.org/html/2501.13956)
- Long-context baselines and commercial assistants on LongMemEval:
  - GPT-4o with full history scores 0.918, against 0.577 for ChatGPT and 0.330 for Coze — [arXiv 2410.10813](https://arxiv.org/html/2410.10813)
  - Long-context models drop 30–55% on LongMemEval_S relative to oracle evidence — [arXiv 2410.10813](https://arxiv.org/html/2410.10813)
- DMR is near saturation (Zep 94.8% vs full conversation 94.4%), and the authors call it marginal — [arXiv 2501.13956](https://arxiv.org/html/2501.13956)
- MemoryAgentBench: see Q1. On multi-hop selective forgetting, all methods score 28% or below — [arXiv 2507.05257](https://arxiv.org/html/2507.05257)

### Inferences
- LongMemEval's "K = V + fact" result is direct evidence for regolith's design: writer-authored cues act as key expansion while the memory body stays intact.
- Zep's loss on assistant-said content shows that extracted-fact indexing can drop what the agent itself said. Regolith's cues are written by the agent, which may partly avoid this.
- The vendor benchmarks (Mem0 on LoCoMo, Zep on LongMemEval) are self-reported, and each vendor's own system wins. Treat cross-system rankings cautiously.

### Gaps
- None of these benchmarks tests exact-identifier recall (paths, error strings) in coding work, which is regolith's main case.

## Q6. Exact-string triggers on error texts or file paths

### Takeaway
There is one clear published example: MemoCoder keys retrieval on error-message similarity using a lexical longest-contiguous-word-run heuristic, not embeddings. Its Pass@1 effect is small or mixed. A 2026 study on repair agents finds that remembering failure gives non-significant gains, and that raw transcripts beat LLM-written lessons. I found no system indexing file paths as recall triggers.

### Cited Findings
- MemoCoder (arXiv 2507.18812):
  - Retrieval is "based on error message similarity", using a Longest Sequential Matching heuristic over alphanumeric words with punctuation stripped — [arXiv 2507.18812](https://arxiv.org/html/2507.18812v1)
  - Up to 10 examples are retrieved, with no minimum similarity cutoff — [arXiv 2507.18812](https://arxiv.org/html/2507.18812v1)
  - Pass@1 gains over zero-shot are +1.9 to +5.7 pts; against Self-Repair the result is mixed (−1.43 to +0.69), and removing RAG did not significantly change Pass@1 — [arXiv 2507.18812](https://arxiv.org/html/2507.18812v1)
- "What Does a Repair Agent Gain from Remembering Its Failure?" (arXiv 2610.41433):
  - Memory conditions add +5.5 to +9.9 pts over a 29.8% retry baseline, none significant — [arXiv 2610.41433](https://arxiv.org/abs/2610.41433)
  - A self-written lesson was 1.7 pts worse than the transcript (gpt-5.4-mini) and 3.5 pts worse (gpt-5.4) — [arXiv 2610.41433](https://arxiv.org/abs/2610.41433)
  - Transcript vs notice-only: +12.2 failures resolved, the only significant contrast among 12 — [arXiv 2610.41433](https://arxiv.org/abs/2610.41433)
  - Retrieval keying is not described — [arXiv 2610.41433](https://arxiv.org/abs/2610.41433)
- Related work found by search, not read: a structurally aligned subtask-level memory for SWE agents argues that global task-similarity retrieval misleads — [arXiv 2602.21611](https://arxiv.org/html/2602.21611v1). Trajectory-informed recovery tips — [arXiv 2603.10600](https://arxiv.org/html/2603.10600). Error memory for clinical coding agents — [arXiv 2609.19721](https://arxiv.org/pdf/2609.19721).

### Inferences
- MemoCoder supports regolith's choice of lexical matching for error texts. A longest-common-token-run is a cheap, explainable partial-match score for error strings, and it tolerates varying line numbers and addresses better than exact equality.
- The repair-agent study warns that the value of the woken content matters as much as matching. A lesson summarized by the agent may lose information that the raw record keeps, so regolith memories should keep provenance or raw evidence.

### Gaps
- I found no published system that indexes file paths as triggers, and no measurement of path-keyed recall.
- I found no published normalization scheme for error texts (stripping line numbers, hex addresses, temp paths) evaluated for recall.
- Reflexion's (arXiv 2303.11366) lesson store was not fetched. As commonly described it keeps a sliding window of recent reflections rather than a keyed index, but this is unverified this session.
