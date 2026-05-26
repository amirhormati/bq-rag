-- Step 3: every chunk has an embedding of the expected dimensionality.
-- Expect: chunk_count > 0, bad_dim = 0, null_embedding = 0.
SELECT
  COUNT(*)                                            AS chunk_count,
  COUNTIF(embedding IS NULL)                          AS null_embedding,
  COUNTIF(ARRAY_LENGTH(embedding) != ${EMBED_DIM})    AS bad_dim,
  MIN(ARRAY_LENGTH(embedding))                        AS min_dim,
  MAX(ARRAY_LENGTH(embedding))                        AS max_dim
FROM `${PROJECT_ID}.${DATASET}.chunks_embedded`;
