-- Object table over the GCS bucket. AI.GENERATE can take ObjectRefs from this
-- table and pull file bytes directly into the model call (no manual download).
CREATE OR REPLACE EXTERNAL TABLE `${PROJECT_ID}.${DATASET}.pdf_objects`
WITH CONNECTION `${CONNECTION_FQN}`
OPTIONS (
  object_metadata = 'SIMPLE',
  uris = ['gs://${GCS_BUCKET}/*']
);
