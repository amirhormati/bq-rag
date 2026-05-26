-- Two-level cache. Exact match by SHA256(query + config); semantic match by
-- VECTOR_SEARCH on query_embedding with cosine ≥ 0.97 (done in the procedure).
CREATE TABLE IF NOT EXISTS `${PROJECT_ID}.${DATASET}.query_cache` (
  cache_key       STRING NOT NULL,
  query_text      STRING,
  query_embedding ARRAY<FLOAT64>,
  answer          STRING,
  citations       JSON,
  doc_ids         ARRAY<STRING>,
  created_at      TIMESTAMP NOT NULL,
  ttl_until       TIMESTAMP NOT NULL
)
CLUSTER BY cache_key;

-- TTL invalidation hook: after re-ingest of a doc_id, run:
--   DELETE FROM rag.query_cache WHERE 'doc-x' IN UNNEST(doc_ids);
-- Wire this into the Step 1 post-hook (Dataform `post_operations`) so cache
-- entries citing a changed doc are evicted automatically.
