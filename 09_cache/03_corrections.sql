-- HITL feedback. Expert corrections that should override model behavior on
-- specific topics. Not wired into the v0 procedure (would require an embedded
-- cosine match on topic and prepending matching corrections to the prompt) —
-- table exists so the schema is stable and the application can write to it.
CREATE TABLE IF NOT EXISTS `${PROJECT_ID}.${DATASET}.corrections` (
  correction_id    STRING NOT NULL,
  topic            STRING NOT NULL,
  topic_embedding  ARRAY<FLOAT64>,
  doc_id           STRING,
  correction_text  STRING NOT NULL,
  created_by       STRING,
  created_at       TIMESTAMP NOT NULL
)
PARTITION BY DATE(created_at)
CLUSTER BY topic;
