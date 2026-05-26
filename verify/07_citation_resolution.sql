-- Step 7: every [Source N] marker in the latest answer resolves to a real chunk_id.
WITH latest AS (
  SELECT query_id, citations, raw_answer
  FROM `${PROJECT_ID}.${DATASET}.trace_log`
  ORDER BY ts DESC LIMIT 1
),
referenced AS (
  -- Extract [Source N] tokens from the answer
  SELECT
    latest.query_id,
    CAST(REGEXP_EXTRACT(m, r'\d+') AS INT64) AS idx
  FROM latest, UNNEST(REGEXP_EXTRACT_ALL(raw_answer, r'\[Source \d+\]')) AS m
),
provided AS (
  SELECT
    latest.query_id,
    CAST(JSON_VALUE(c, '$.idx') AS INT64) AS idx,
    JSON_VALUE(c, '$.chunk_id')           AS chunk_id
  FROM latest, UNNEST(JSON_QUERY_ARRAY(citations)) AS c
)
SELECT
  r.query_id, r.idx,
  p.chunk_id,
  IF(p.chunk_id IS NULL, 'MISSING_CITATION', 'ok') AS status
FROM referenced r
LEFT JOIN provided p USING (query_id, idx)
ORDER BY r.idx;
