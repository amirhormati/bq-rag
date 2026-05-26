# bq-rag

A BigQuery-native, SQL-first implementation of the 10-step RAG pipeline from [this Medium article](https://medium.com/@visrow/how-to-design-a-rag-pipeline-for-10-million-documents-with-zero-hallucination-live-demo-057e37bcdbf6).

PDFs in GCS → text extraction with Gemini → chunked + normalized → hybrid retrieval (real BM25 + vector cosine) → Gemini-as-cross-encoder rerank → confidence gate → constrained generation with citations → hallucination check → eval / cache / trace logs. The whole pipeline lives in one BigQuery dataset; the user-facing entry point is a single stored procedure.

Design doc: `/Users/mona/.claude/plans/read-this-document-https-medium-com-visr-bright-bentley.md`.

---

## Quickstart

```bash
cp config.example.sh config.sh
$EDITOR config.sh                  # set PROJECT_ID, GCS_BUCKET, CONNECTION_ID
source config.sh

./run.sh setup                     # dataset, connection, remote models, object table
./run.sh ingest                    # PDF → raw_documents → documents → chunks
./run.sh retrieve                  # embeddings, indexes, BM25 stats, hybrid_retrieve TVF
./run.sh procedure                 # source_authority + retrieve_and_answer procedure
./run.sh eval                      # eval_log + rolling-faithfulness rollup
./run.sh cache                     # query_cache, sessions, corrections
./run.sh trace                     # trace_log
./run.sh verify                    # smoke-test queries from the plan

# or just:
./run.sh all
```

Then call the procedure:

```sql
DECLARE answer STRING; DECLARE citations JSON;
DECLARE confidence FLOAT64; DECLARE faithfulness FLOAT64; DECLARE warning STRING;

CALL `${PROJECT_ID}.rag.retrieve_and_answer`(
  'what does clause 4.2 say about termination',
  'session-123',
  answer, citations, confidence, faithfulness, warning
);
SELECT answer, confidence, faithfulness, warning, citations;
```

One CALL writes one row each to `rag.eval_log` and `rag.trace_log`, and (on cache miss with passing faithfulness) one row to `rag.query_cache`.

---

## Prerequisites

- **GCP project** with billing enabled, BigQuery + Vertex AI APIs on.
- **GCS bucket** containing the documents you want to ingest (PDFs, HTML, DOCX — anything Gemini can read).
- **gcloud + bq** authenticated locally:
  ```bash
  gcloud auth login
  gcloud auth application-default login
  gcloud config set project YOUR_PROJECT
  ```
- **envsubst** for templating (`brew install gettext` on macOS).
- A **Cloud Resource connection** — `00_setup/02_connection.sh` creates it and grants the connection's service account `roles/aiplatform.user` + `roles/storage.objectViewer`.

---

## Architecture

```
GCS (PDFs)
   │  object table (rag.pdf_objects)
   ▼
raw_documents              ── Step 1a: Gemini text extraction
   │
   ▼
documents                  ── Step 1b: NFC normalize, control chars, dedupe by SHA256
   │
   ▼
chunks                     ── Step 1c: 2048-char window, 256-char overlap
   │
   ├──► chunks_embedded         (gemini-embedding-001, VECTOR_INDEX IVF cosine)
   ├──► chunks_tokens           (one row per (chunk, term, tf), CLUSTER BY token)
   ├──► chunks_doc_len          (per-chunk token count)
   ├──► bm25_stats              (per-token df + IDF, CLUSTER BY token)
   └──► bm25_corpus_meta        (N, avgdl — 1 row)
              │
              ▼
   hybrid_retrieve(q, qe, α, k) ── Step 2: real BM25 ∪ vector, fused with α
              │
              ▼
   retrieve_and_answer(...)
       │
       ├── Step 3: AI.SCORE rerank (top-30 → top-5)
       ├── Step 4: confidence gate (0.5 retrieval / 0.2 freshness / 0.2 authority / 0.1 agreement)
       ├── Step 5+6: AI.GENERATE with [Source N] citations, temp=0.0
       └── Step 7: AI.GENERATE_TABLE claims + AI.GENERATE_BOOL grounding
              │
              ├──► eval_log     ── Step 8: faithfulness, latencies (one row per call)
              ├──► query_cache  ── Step 9: SHA256(query|config) key, 7-day TTL
              └──► trace_log    ── Step 10: prompt, raw answer, candidates, scores
```

---

## Step by step

### Step 1 — Ingest + normalize (`01_ingest/`)

**`01_raw_documents.sql`** — `AI.GENERATE` over the GCS object table. The `(text, ref)` tuple form feeds the ObjectRef into Gemini and pulls back markdown-formatted text. `temperature=0.0` to keep extraction deterministic; `max_output_tokens=8192` accommodates long PDFs.

**`02_documents.sql`** — pure SQL normalization: NFC unicode (so visually identical strings match), strip C0 control characters (PDF artifacts), collapse whitespace runs, hash content with SHA256, dedupe via `QUALIFY ROW_NUMBER()`. The `domain` field is derived from the first folder under the bucket — used later as a trust signal.

**`03_chunks.sql`** — fixed-window chunking via `GENERATE_ARRAY(0, LENGTH(text), 1792)` with `SUBSTR(text, pos+1, 2048)`. That's a 2048-char window (~512 tokens for English) with 256 chars (~64 tokens) of overlap. Chunks shorter than 200 chars are dropped (trailing fragments).

### Step 2 — Hybrid retrieval (`02_retrieve/`)

**`01_chunks_embedded.sql`** — `ML.GENERATE_EMBEDDING` over all chunks with `task_type='RETRIEVAL_DOCUMENT'`. `gemini-embedding-001` supports asymmetric query/passage embeddings; the procedure passes `'RETRIEVAL_QUERY'` at search time. `output_dimensionality=1536` is the configured tradeoff between quality and storage.

**`02_vector_index.sql`** — `CREATE VECTOR INDEX ... INDEX_TYPE='IVF', DISTANCE_TYPE='COSINE'`. Optional below ~1M rows, but cheap to create early. Recreate after large inserts.

**`03_bm25_stats.sql`** — builds four tables in one script:
- `chunks_tokens(chunk_id, token, tf)` — tokenized via `TEXT_ANALYZE(... 'LOG_ANALYZER')`, clustered by token so per-query joins stay cheap.
- `chunks_doc_len(chunk_id, doc_len)` — token count per chunk.
- `bm25_corpus_meta(N, avgdl)` — 1 row.
- `bm25_stats(token, df, idf)` — IDF computed as `ln((N - df + 0.5) / (df + 0.5) + 1)` (BM25+ variant).

BigQuery's `SEARCH()` returns a boolean, not a score, so we materialize these statistics ourselves and compute the BM25 formula in SQL at query time inside `hybrid_retrieve`.

**`04_search_index.sql`** — optional `SEARCH INDEX` over `chunk_text`. Not load-bearing for BM25 scoring (that's computed from `chunks_tokens`) — exists so `SEARCH()` predicates in ad-hoc queries are fast.

**`05_hybrid_retrieve.sql`** — table-valued function `hybrid_retrieve(query_text, query_embedding, alpha, k)`. Internally:
1. `VECTOR_SEARCH` returns the top-30 by cosine similarity.
2. The query is tokenized with the same `LOG_ANALYZER` and BM25 is computed via `Σ IDF × tf·(k1+1) / (tf + k1·(1-b+b·dl/avgdl))` with k1=1.2, b=0.75, on the top-30 by raw BM25.
3. Both score lists are min-max normalized and fused: `α · vec + (1-α) · bm25`.
4. Returns the top-k by fused score.

### Step 3 — Stage-2 rerank (`03_07_procedure/02_retrieve_and_answer.sql`)

`AI.RANK` does not exist in BigQuery; the SQL-first replacement is **`AI.SCORE`** — Gemini rates each `(query, chunk)` pair against a natural-language rubric and returns a `FLOAT64`. The procedure runs one `AI.SCORE` call per candidate (capped at `TOP_K_CANDIDATES=30` from config), then `ORDER BY rerank_score DESC LIMIT TOP_K_FINAL=5`.

This is LLM-as-reranker — meaningfully weaker than a true cross-encoder, but it keeps the pipeline in SQL. Upgrade path is a Cloud Run remote function wrapping the Vertex AI Ranking API.

### Step 4 — Confidence gate

Pure SQL inside the procedure. Per the article: 50% retrieval score (rerank result), 20% freshness (`exp(-years/2)` decay), 20% authority (lookup in `rag.source_authority` — defaults to 0.5 for unlisted domains), 10% cross-chunk agreement (chunks per doc / total chunks). If `MAX(confidence) < CONFIDENCE_THRESHOLD` (default 0.65), the procedure returns `"Insufficient information."` without calling generation.

### Step 5+6 — Constrained generation with citations

`AI.GENERATE` with `temperature=0.0` and a system prompt that:
1. restricts to provided Context only,
2. mandates `[Source N]` citation for every assertion,
3. requires the exact `"Insufficient information."` literal when context is insufficient,
4. forbids prior knowledge and speculation.

The Context is built by `STRING_AGG(FORMAT('[Source %d] (%s)\n%s', idx, doc_id, chunk_text))` ordered by chunk_confidence. A parallel `ARRAY_AGG(STRUCT(idx, chunk_id, doc_id, char_offset, rerank_score, chunk_confidence))` produces the JSON citation array that travels with the answer.

Session memory: the procedure pulls the last 4 turns from `rag.sessions` for the active `session_id` and prepends them under `"Prior conversation:"`. The application is expected to insert user/assistant turns after each call.

### Step 7 — Hallucination verify

Two-pass, both inside the procedure:

**Pass 1**: `AI.GENERATE_TABLE` with `output_schema='claim STRING'` returns one row per atomic factual claim — no JSON parsing.

**Pass 2**: `AI.GENERATE_BOOL` over each (claim, context) pair returns a real `BOOL`. Faithfulness is then `SAFE_DIVIDE(COUNTIF(grounded), COUNT(*))`. If below `FAITHFULNESS_THRESHOLD` (0.80), `warning='low_faithfulness'` is set in the result and the entry is *not* cached.

`unsupported_claims` (the array of claims that failed grounding) gets written to `trace_log` so a UI can highlight them inline.

### Step 8 — Continuous evaluation (`08_eval/`)

**`01_eval_log.sql`** — one row per procedure call, partitioned by date. Includes per-stage timings (`retrieval_ms`, `rerank_ms`, `generate_ms`, `verify_ms`, `total_ms`), `cache_hit`, `max_confidence`, `faithfulness`, and the final answer. `context_relevance` and `answer_relevance` (token-overlap metrics) are left for an offline scheduled query — they don't need to block the synchronous call.

**`02_rolling_faithfulness.sql`** — creates a `rolling_faithfulness` rollup table and contains the body of a scheduled query that should run every ~5 minutes. The header comment shows the `bq query --schedule=...` invocation. Cloud Monitoring alerts on `faithfulness_1h < 0.75`.

### Step 9 — Caching + memory (`09_cache/`)

**`01_query_cache.sql`** — `cache_key = SHA256(query_text || model || alpha || top_k)`. The procedure does an exact-key lookup before any retrieval; on hit it returns the cached answer/citations and records `cache_hit=TRUE`. Entries have a 7-day TTL. The comment shows the TTL-invalidation hook to wire into ingest (delete cache rows whose `doc_ids` intersect with re-ingested docs).

**`02_sessions.sql`** — `(session_id, ts, role, content)`. The procedure pulls the most recent 4 turns and prepends them to the prompt.

**`03_corrections.sql`** — HITL feedback table with a topic embedding column. Not wired into the v0 procedure (adds cosine-match complexity to every call) — schema is stable so the app can write to it now and a future procedure version can read from it.

### Step 10 — Observability (`10_trace/`)

**`01_trace_log.sql`** — heavier per-row than eval_log: the exact prompt sent to `AI.GENERATE`, the raw answer before citation parsing, the citation JSON, the unsupported-claims array, plus warning/confidence/faithfulness. Sample by `MOD(FARM_FINGERPRINT(query_id), 100) < 10` if volume becomes a concern.

For per-job cost and latency without any extra logging, query `INFORMATION_SCHEMA.JOBS_BY_PROJECT` filtered by `labels.pipeline='rag'`. The procedure could set query labels via `SET @@query_label = ...` per stage; not done in v0 but easy to add.

---

## Configuration reference

All `*.sql` files use `${VAR}` placeholders resolved via `envsubst` from `config.sh`. The defaults in `config.example.sh`:

| Variable | Default | Purpose |
|----------|---------|---------|
| `PROJECT_ID` | — | GCP project |
| `REGION` | `us` | Connection region (lowercase) |
| `LOCATION` | `US` | Dataset location (uppercase, multi-region) |
| `DATASET` | `rag` | BQ dataset name |
| `GCS_BUCKET` | — | bucket holding the documents |
| `CONNECTION_ID` | `vertex_conn` | short name for the BQ↔Vertex connection |
| `EMBED_MODEL` | `gemini-embedding-001` | embedding model endpoint |
| `GEN_MODEL` | `gemini-2.5-flash` | generation / scoring model |
| `EMBED_DIM` | `1536` | output_dimensionality for `ML.GENERATE_EMBEDDING` |
| `ALPHA` | `0.5` | vector / BM25 fusion weight |
| `TOP_K_CANDIDATES` | `30` | candidates from hybrid_retrieve before rerank |
| `TOP_K_FINAL` | `5` | chunks kept after rerank, fed to generation |
| `CONFIDENCE_THRESHOLD` | `0.65` | gate below which procedure returns "Insufficient information." |
| `FAITHFULNESS_THRESHOLD` | `0.80` | below this, `warning='low_faithfulness'` and answer is not cached |

---

## Verification

`./run.sh verify` runs all nine SQL files in `verify/` in order. Each one corresponds to a step in the plan's verification checklist:

| File | What it checks |
|------|----------------|
| `01_ingest_sanity.sql` | doc count, no nulls, no duplicate hashes, text length distribution |
| `02_embeddings_shape.sql` | every chunk has an embedding of `EMBED_DIM` |
| `03_bm25_sanity.sql` | stop-words have low IDF, rare terms have high IDF; `N`/`avgdl` match actuals |
| `04_hybrid_retrieve_smoke.sql` | calls `hybrid_retrieve` directly on a known query; you should see the gold chunk in top-30 |
| `05_procedure_smoke.sql` | end-to-end procedure call returns an answer with citations |
| `06_confidence_gate.sql` | unrelated query → `"Insufficient information."` |
| `07_citation_resolution.sql` | every `[Source N]` in the latest answer resolves to a real chunk_id |
| `08_cache_check.sql` | second call to the same query hits the cache; `total_ms` drops 5×+ |
| `09_latency_breakdown.sql` | p50/p95 per stage over the last hour |

Edit the query strings inside `04_*`, `05_*`, `06_*`, and `08_*` to match a question your corpus actually answers — the defaults reference a hypothetical "clause 4.2".

---

## Signature caveats

These `AI.*` function shapes follow current docs but BigQuery's AI surface has churned recently. Verify before the first production run:

- **`AI.GENERATE(prompt => (text, ref), ...)`** — multimodal tuple form for ObjectRefs. Used in `01_ingest/01_raw_documents.sql`. Smoke-test on one PDF before running batch ingest.
- **`AI.SCORE((prompt), connection_id=>..., endpoint=>...).result`** — used inline in the procedure. The `.result` accessor extracts the `FLOAT64` from the returned struct.
- **`AI.GENERATE_TABLE(prompt=>..., output_schema='col TYPE, ...')`** — claim extraction in the procedure.
- **`AI.GENERATE_BOOL(prompt=>..., ...).result`** — per-claim grounding.
- **`TEXT_ANALYZE(text, analyzer=>'LOG_ANALYZER')`** — returns `ARRAY<STRING>`. Used at index-build time and inside the hybrid TVF.

If any of these error on first run, the fix is usually swapping named-arg (`=>`) for positional or `STRUCT(... AS ...)` form. The call sites are right; only the surface syntax may shift.

---

## Scaling notes (toward 1M chunks)

- **Embedding job size**: `ML.GENERATE_EMBEDDING` over 1M rows in one shot will hit per-job quotas. Run as a `MERGE` driven by `WHERE chunk_id NOT IN (SELECT chunk_id FROM chunks_embedded)` in batches.
- **Vector index**: at 1M+, use IVF with `num_lists ≈ sqrt(N)` and `fraction_lists_to_search ∈ [0.01, 0.05]`. Rebuild after large inserts.
- **BM25 build**: at 1M chunks × ~500 tokens, `chunks_tokens` is ~500M rows (~tens of GB). Clustering by token keeps per-query joins cheap. Full rebuild at v0; switch to incremental MERGE-based updates once the corpus stabilizes.
- **Cost**: dominant line item is embedding generation (~$0.0001/1K chars for `gemini-embedding-001`). ~$200 one-time for 1M chunks × 2KB; ~$0.10 per 1K queries for generation. Caching is the biggest cost lever.
- **Reranker cost**: `AI.SCORE` is one Gemini call per candidate. 30 candidates × ~50 tokens overhead dominates per-query latency. Drop `TOP_K_CANDIDATES` to 20 if rerank latency is a concern.

---

## Layout

```
00_setup/         dataset, connection, remote models, object table
01_ingest/        AI.GENERATE on PDFs → normalize → chunk
02_retrieve/      embed + vector index + BM25 stats (4 tables) + hybrid_retrieve TVF
03_07_procedure/  source_authority + retrieve_and_answer (Steps 3–7)
08_eval/          eval_log + rolling-faithfulness rollup
09_cache/         query_cache, sessions, corrections
10_trace/         trace_log
verify/           smoke tests (one file per checklist item)
config.example.sh template config — copy to config.sh, edit, source
run.sh            orchestrator: ./run.sh [setup|ingest|retrieve|procedure|eval|cache|trace|verify|all]
```

---

## Limitations / explicitly not done

- No Python notebooks or dbt-python models. Everything is SQL + a thin bash orchestrator.
- No external vector DB. `VECTOR_INDEX` is sufficient at the target scale.
- No streaming ingestion. PDFs land in GCS, `./run.sh ingest` picks them up.
- No fine-tuned cross-encoder. `AI.SCORE` replaces it. Upgrade path is a Cloud Run remote function wrapping the Vertex AI Ranking API.
- HITL corrections table exists but is not wired into the v0 procedure.
- Sentence-aware / semantic chunking is not implemented — fixed-window is good enough at this scale.
