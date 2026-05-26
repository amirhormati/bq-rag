-- Document-side embeddings. task_type='RETRIEVAL_DOCUMENT' tells gemini-embedding-001
-- to produce passage embeddings (asymmetric with the 'RETRIEVAL_QUERY' side
-- used at query time inside the procedure).
CREATE OR REPLACE TABLE `${PROJECT_ID}.${DATASET}.chunks_embedded`
PARTITION BY DATE(ingested_at)
CLUSTER BY domain AS
SELECT
  chunk_id, doc_id, domain, source_updated_at, content_hash, char_offset, chunk_text,
  ml_generate_embedding_result AS embedding
FROM ML.GENERATE_EMBEDDING(
  MODEL `${PROJECT_ID}.${DATASET}.embedder`,
  (SELECT chunk_id, doc_id, domain, source_updated_at, content_hash, char_offset,
          chunk_text AS content
   FROM `${PROJECT_ID}.${DATASET}.chunks`),
  STRUCT(
    TRUE AS flatten_json_output,
    'RETRIEVAL_DOCUMENT' AS task_type,
    ${EMBED_DIM} AS output_dimensionality
  )
);
