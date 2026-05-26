-- Step 4 (hybrid retrieval): call hybrid_retrieve directly with a known-answer query.
-- Replace the @query string with one that has a clear gold chunk in your corpus.
DECLARE q STRING DEFAULT 'what does clause 4.2 say about termination';

-- Embed the query (RETRIEVAL_QUERY task type, asymmetric with corpus side).
DECLARE qe ARRAY<FLOAT64>;
SET qe = (
  SELECT ml_generate_embedding_result
  FROM ML.GENERATE_EMBEDDING(
    MODEL `${PROJECT_ID}.${DATASET}.embedder`,
    (SELECT q AS content),
    STRUCT(TRUE AS flatten_json_output,
           'RETRIEVAL_QUERY' AS task_type,
           ${EMBED_DIM} AS output_dimensionality)
  ) LIMIT 1
);

SELECT chunk_id, doc_id, fused_score,
       SUBSTR(chunk_text, 1, 200) AS preview
FROM `${PROJECT_ID}.${DATASET}.hybrid_retrieve`(q, qe, ${ALPHA}, ${TOP_K_CANDIDATES});
