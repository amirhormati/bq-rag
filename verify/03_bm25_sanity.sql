-- Step 4 (BM25 isolation): IDF distribution sanity.
-- Expect: stop-words (the, a, of, in) have low IDF; rare distinctive terms have high IDF.
SELECT 'stop-word sample'   AS section, token, df, idf
FROM `${PROJECT_ID}.${DATASET}.bm25_stats`
WHERE token IN ('the','a','of','in','to','and','is','for')
UNION ALL
SELECT 'highest IDF sample' AS section, token, df, idf
FROM `${PROJECT_ID}.${DATASET}.bm25_stats`
WHERE df >= 2  -- filter pure singletons
ORDER BY section, idf DESC
LIMIT 30;

-- Corpus meta sanity. avgdl should match SUM(doc_len)/N; check N matches chunk count.
SELECT
  m.N AS N_in_meta,
  (SELECT COUNT(*) FROM `${PROJECT_ID}.${DATASET}.chunks_embedded`) AS N_actual,
  m.avgdl,
  (SELECT AVG(doc_len) FROM `${PROJECT_ID}.${DATASET}.chunks_doc_len`) AS avgdl_actual,
  m.computed_at
FROM `${PROJECT_ID}.${DATASET}.bm25_corpus_meta` m;
