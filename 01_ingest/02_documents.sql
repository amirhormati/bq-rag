-- Normalize: NFC unicode, strip control chars, collapse whitespace, dedupe by content hash.
-- The `domain` tag = first folder under the bucket (lets you weight authority later).
CREATE OR REPLACE TABLE `${PROJECT_ID}.${DATASET}.documents`
PARTITION BY DATE(ingested_at) AS
SELECT
  doc_id,
  source_updated_at,
  ingested_at,
  REGEXP_EXTRACT(doc_id, r'([^/]+)$')                 AS filename,
  REGEXP_EXTRACT(doc_id, r'gs://[^/]+/([^/]+)/')      AS domain,
  TO_HEX(SHA256(raw_text))                            AS content_hash,
  REGEXP_REPLACE(
    REGEXP_REPLACE(NORMALIZE(raw_text, NFC), r'[\x00-\x08\x0B\x0C\x0E-\x1F]', ''),
    r'\s+', ' '
  )                                                   AS text
FROM `${PROJECT_ID}.${DATASET}.raw_documents`
QUALIFY ROW_NUMBER() OVER (
  PARTITION BY TO_HEX(SHA256(raw_text)) ORDER BY ingested_at
) = 1;
