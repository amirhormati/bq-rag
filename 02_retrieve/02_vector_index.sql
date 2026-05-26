-- IVF index for VECTOR_SEARCH. Optional at <1M rows, recommended above.
-- Rebuild after large inserts; BQ won't auto-rebalance at high churn.
CREATE OR REPLACE VECTOR INDEX `${PROJECT_ID}.${DATASET}.chunks_vec_idx`
ON `${PROJECT_ID}.${DATASET}.chunks_embedded`(embedding)
OPTIONS (index_type = 'IVF', distance_type = 'COSINE');
