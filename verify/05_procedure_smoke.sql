-- Steps 5-7: end-to-end procedure call. Picks up rerank → confidence → generate → verify.
DECLARE answer STRING;
DECLARE citations JSON;
DECLARE confidence FLOAT64;
DECLARE faithfulness FLOAT64;
DECLARE warning STRING;

CALL `${PROJECT_ID}.${DATASET}.retrieve_and_answer`(
  'what does clause 4.2 say about termination',
  'verify-session-001',
  answer, citations, confidence, faithfulness, warning
);

SELECT answer, confidence, faithfulness, warning,
       JSON_QUERY_ARRAY(citations) AS citation_array;
