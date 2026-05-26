-- Hybrid retrieval: vector (cosine via VECTOR_SEARCH) ∪ real BM25 (computed
-- from chunks_tokens/bm25_stats/bm25_corpus_meta). Caller passes alpha to
-- weight vector vs BM25; k controls final candidate count.
CREATE OR REPLACE TABLE FUNCTION `${PROJECT_ID}.${DATASET}.hybrid_retrieve`(
  query_text STRING,
  query_embedding ARRAY<FLOAT64>,
  alpha FLOAT64,
  k INT64
) AS (
  WITH vec AS (
    SELECT
      base.chunk_id, base.doc_id, base.chunk_text, base.domain, base.source_updated_at,
      1 - distance AS vec_score
    FROM VECTOR_SEARCH(
      TABLE `${PROJECT_ID}.${DATASET}.chunks_embedded`, 'embedding',
      (SELECT query_embedding AS embedding),
      top_k => 30,
      distance_type => 'COSINE',
      options => '{"fraction_lists_to_search": 0.05}'
    )
  ),
  q_tokens AS (
    SELECT DISTINCT token
    FROM UNNEST(TEXT_ANALYZE(query_text, analyzer => 'LOG_ANALYZER')) AS token
  ),
  bm_raw AS (
    SELECT
      ct.chunk_id,
      SUM(
        bs.idf
        * (ct.tf * (1.2 + 1))
        / (ct.tf + 1.2 * (1 - 0.75 + 0.75 * dl.doc_len / m.avgdl))
      ) AS bm25
    FROM q_tokens q
    JOIN `${PROJECT_ID}.${DATASET}.chunks_tokens`     ct USING (token)
    JOIN `${PROJECT_ID}.${DATASET}.bm25_stats`        bs USING (token)
    JOIN `${PROJECT_ID}.${DATASET}.chunks_doc_len`    dl ON dl.chunk_id = ct.chunk_id
    CROSS JOIN `${PROJECT_ID}.${DATASET}.bm25_corpus_meta` m
    GROUP BY ct.chunk_id
  ),
  bm AS (
    SELECT
      br.chunk_id, ce.doc_id, ce.chunk_text, ce.domain, ce.source_updated_at,
      br.bm25 AS bm_score_raw
    FROM bm_raw br
    JOIN `${PROJECT_ID}.${DATASET}.chunks_embedded` ce USING (chunk_id)
    ORDER BY br.bm25 DESC
    LIMIT 30
  ),
  bm_norm AS (
    SELECT
      *,
      SAFE_DIVIDE(
        bm_score_raw - MIN(bm_score_raw) OVER(),
        NULLIF(MAX(bm_score_raw) OVER() - MIN(bm_score_raw) OVER(), 0)
      ) AS bm_score
    FROM bm
  ),
  unioned AS (
    SELECT
      chunk_id, doc_id, chunk_text, domain, source_updated_at,
      vec_score, CAST(NULL AS FLOAT64) AS bm_score
    FROM vec
    UNION ALL
    SELECT
      chunk_id, doc_id, chunk_text, domain, source_updated_at,
      CAST(NULL AS FLOAT64) AS vec_score, bm_score
    FROM bm_norm
  )
  SELECT
    chunk_id,
    ANY_VALUE(doc_id)            AS doc_id,
    ANY_VALUE(chunk_text)        AS chunk_text,
    ANY_VALUE(domain)            AS domain,
    ANY_VALUE(source_updated_at) AS source_updated_at,
    alpha * IFNULL(MAX(vec_score), 0)
      + (1 - alpha) * IFNULL(MAX(bm_score), 0) AS fused_score
  FROM unioned
  GROUP BY chunk_id
  ORDER BY fused_score DESC
  LIMIT k
);
