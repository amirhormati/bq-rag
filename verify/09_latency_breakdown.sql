-- Step 10: per-stage latency distribution across recent queries. Tune knobs
-- (fraction_lists_to_search, TOP_K_CANDIDATES) if any stage's p95 is too high.
SELECT
  COUNT(*) AS n,
  COUNTIF(cache_hit) AS cache_hits,
  APPROX_QUANTILES(retrieval_ms, 100)[OFFSET(50)] AS retrieval_p50,
  APPROX_QUANTILES(retrieval_ms, 100)[OFFSET(95)] AS retrieval_p95,
  APPROX_QUANTILES(rerank_ms,    100)[OFFSET(50)] AS rerank_p50,
  APPROX_QUANTILES(rerank_ms,    100)[OFFSET(95)] AS rerank_p95,
  APPROX_QUANTILES(generate_ms,  100)[OFFSET(50)] AS generate_p50,
  APPROX_QUANTILES(generate_ms,  100)[OFFSET(95)] AS generate_p95,
  APPROX_QUANTILES(verify_ms,    100)[OFFSET(50)] AS verify_p50,
  APPROX_QUANTILES(verify_ms,    100)[OFFSET(95)] AS verify_p95,
  APPROX_QUANTILES(total_ms,     100)[OFFSET(50)] AS total_p50,
  APPROX_QUANTILES(total_ms,     100)[OFFSET(95)] AS total_p95
FROM `${PROJECT_ID}.${DATASET}.eval_log`
WHERE ts > TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 1 HOUR);
