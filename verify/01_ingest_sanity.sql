-- Step 2 of the plan's verification: ingest sanity.
-- Expect: doc_count > 0, no nulls in `text`, no duplicate content_hash, reasonable text lengths.
SELECT
  COUNT(*)                          AS doc_count,
  COUNT(DISTINCT content_hash)      AS unique_hashes,
  COUNTIF(text IS NULL)             AS null_text,
  COUNTIF(LENGTH(text) < 100)       AS tiny_docs,
  AVG(LENGTH(text))                 AS avg_text_len,
  APPROX_QUANTILES(LENGTH(text), 4) AS text_len_quartiles
FROM `${PROJECT_ID}.${DATASET}.documents`;
