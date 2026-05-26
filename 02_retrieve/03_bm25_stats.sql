-- BM25 corpus statistics. Run once after chunks_embedded is built (or after each
-- ingest batch). Four tables, all clustered on join keys to keep per-query cost low.

-- 1. Tokenize every chunk once. One row per (chunk, term, tf).
CREATE OR REPLACE TABLE `${PROJECT_ID}.${DATASET}.chunks_tokens`
CLUSTER BY token AS
WITH toks AS (
  SELECT
    chunk_id,
    TEXT_ANALYZE(chunk_text, analyzer => 'LOG_ANALYZER') AS tokens
  FROM `${PROJECT_ID}.${DATASET}.chunks_embedded`
)
SELECT chunk_id, token, COUNT(*) AS tf
FROM toks, UNNEST(tokens) AS token
GROUP BY chunk_id, token;

-- 2. Per-chunk doc length (in tokens).
CREATE OR REPLACE TABLE `${PROJECT_ID}.${DATASET}.chunks_doc_len`
CLUSTER BY chunk_id AS
SELECT chunk_id, SUM(tf) AS doc_len
FROM `${PROJECT_ID}.${DATASET}.chunks_tokens`
GROUP BY chunk_id;

-- 3. Corpus-wide N and avgdl. Single-row table.
CREATE OR REPLACE TABLE `${PROJECT_ID}.${DATASET}.bm25_corpus_meta` AS
SELECT
  COUNT(*) AS N,
  AVG(doc_len) AS avgdl,
  CURRENT_TIMESTAMP() AS computed_at
FROM `${PROJECT_ID}.${DATASET}.chunks_doc_len`;

-- 4. Per-token df + IDF. BM25+ variant: ln((N - df + 0.5) / (df + 0.5) + 1)
CREATE OR REPLACE TABLE `${PROJECT_ID}.${DATASET}.bm25_stats`
CLUSTER BY token AS
WITH df AS (
  SELECT token, COUNT(DISTINCT chunk_id) AS df
  FROM `${PROJECT_ID}.${DATASET}.chunks_tokens`
  GROUP BY token
)
SELECT
  df.token,
  df.df,
  LN((m.N - df.df + 0.5) / (df.df + 0.5) + 1) AS idf
FROM df CROSS JOIN `${PROJECT_ID}.${DATASET}.bm25_corpus_meta` m;
