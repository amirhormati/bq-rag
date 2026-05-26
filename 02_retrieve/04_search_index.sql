-- Cheap candidate-set prefilter. Not load-bearing for BM25 score (that's
-- computed from chunks_tokens), but lets hybrid_retrieve narrow the BM25 join
-- to only chunks that share at least one token with the query.
CREATE SEARCH INDEX IF NOT EXISTS `${PROJECT_ID}.${DATASET}.chunks_fts_idx`
ON `${PROJECT_ID}.${DATASET}.chunks_embedded`(chunk_text)
OPTIONS (analyzer = 'LOG_ANALYZER');
