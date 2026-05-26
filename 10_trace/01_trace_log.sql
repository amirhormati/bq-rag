-- Heavier per-row than eval_log. Sample-able — drop a percentage if cost
-- becomes a concern. Queryable by query_id to debug a specific call end-to-end.
CREATE TABLE IF NOT EXISTS `${PROJECT_ID}.${DATASET}.trace_log` (
  query_id           STRING NOT NULL,
  query_text         STRING,
  session_id         STRING,
  ts                 TIMESTAMP NOT NULL,
  prompt             STRING,            -- exact prompt sent to AI.GENERATE
  raw_answer         STRING,            -- before citation parsing
  citations          JSON,
  unsupported_claims ARRAY<STRING>,
  confidence         FLOAT64,
  faithfulness       FLOAT64,
  warning            STRING,
  cache_hit          BOOL
)
PARTITION BY DATE(ts)
CLUSTER BY query_id;
