-- Step 9: re-running the same query should hit the cache and be much faster.
-- Run verify/05_procedure_smoke.sql FIRST so there's a cached entry, then run this.
DECLARE answer STRING;
DECLARE citations JSON;
DECLARE confidence FLOAT64;
DECLARE faithfulness FLOAT64;
DECLARE warning STRING;

CALL `${PROJECT_ID}.${DATASET}.retrieve_and_answer`(
  'what does clause 4.2 say about termination',
  'verify-session-cache',
  answer, citations, confidence, faithfulness, warning
);

-- Compare timings: cache_hit should be TRUE and total_ms 5×+ lower than the first run.
SELECT query_id, ts, cache_hit, retrieval_ms, rerank_ms, generate_ms, total_ms
FROM `${PROJECT_ID}.${DATASET}.eval_log`
WHERE query_text = 'what does clause 4.2 say about termination'
ORDER BY ts DESC
LIMIT 3;
