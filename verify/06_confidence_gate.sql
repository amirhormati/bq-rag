-- Step 6: query unrelated to the corpus should trip the confidence gate.
-- Expect: answer = 'Insufficient information.', warning = 'below_confidence_threshold'.
DECLARE answer STRING;
DECLARE citations JSON;
DECLARE confidence FLOAT64;
DECLARE faithfulness FLOAT64;
DECLARE warning STRING;

CALL `${PROJECT_ID}.${DATASET}.retrieve_and_answer`(
  'what is the airspeed velocity of an unladen swallow',
  'verify-session-002',
  answer, citations, confidence, faithfulness, warning
);

SELECT answer, confidence, warning;
