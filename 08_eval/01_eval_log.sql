-- One row per query into the procedure. Light enough to be written synchronously.
CREATE TABLE IF NOT EXISTS `${PROJECT_ID}.${DATASET}.eval_log` (
  query_id          STRING NOT NULL,
  query_text        STRING,
  ts                TIMESTAMP NOT NULL,
  context_relevance FLOAT64,        -- computed offline (token overlap query ∩ context)
  faithfulness      FLOAT64,        -- AI.GENERATE_BOOL grounding ratio
  answer_relevance  FLOAT64,        -- computed offline (token overlap query ∩ answer)
  retrieval_ms      INT64,
  rerank_ms         INT64,
  generate_ms       INT64,
  verify_ms         INT64,
  total_ms          INT64,
  cache_hit         BOOL,
  num_candidates    INT64,
  max_confidence    FLOAT64,
  answer            STRING
)
PARTITION BY DATE(ts)
CLUSTER BY query_id;
