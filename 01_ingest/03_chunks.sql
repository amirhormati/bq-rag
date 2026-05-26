-- Fixed-window chunking: 2048-char window (~512 tokens), 256-char overlap.
-- Drop chunks shorter than 200 chars (trailing fragments).
CREATE OR REPLACE TABLE `${PROJECT_ID}.${DATASET}.chunks`
PARTITION BY DATE(ingested_at)
CLUSTER BY domain, doc_id AS
WITH windowed AS (
  SELECT
    doc_id, domain, source_updated_at, ingested_at, content_hash,
    pos AS char_offset,
    SUBSTR(text, pos + 1, 2048) AS chunk_text
  FROM `${PROJECT_ID}.${DATASET}.documents`,
       UNNEST(GENERATE_ARRAY(0, LENGTH(text), 1792)) AS pos  -- stride = 2048 - 256 overlap
)
SELECT
  GENERATE_UUID() AS chunk_id,
  doc_id, domain, source_updated_at, ingested_at, content_hash, char_offset,
  chunk_text
FROM windowed
WHERE LENGTH(chunk_text) > 200;
