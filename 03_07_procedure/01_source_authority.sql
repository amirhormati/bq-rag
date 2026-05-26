-- Hand-curated trust weights per domain (= top-level folder under the bucket).
-- Domains not listed fall back to 0.5 in the confidence gate.
CREATE TABLE IF NOT EXISTS `${PROJECT_ID}.${DATASET}.source_authority` (
  domain STRING NOT NULL,
  weight FLOAT64 NOT NULL,
  notes STRING
);

-- Examples — adjust to your corpus:
-- MERGE INTO `${PROJECT_ID}.${DATASET}.source_authority` T
-- USING (
--   SELECT 'contracts'   AS domain, 1.0 AS weight, 'primary legal source'        AS notes UNION ALL
--   SELECT 'policies',                0.9,         'internal policy docs'                UNION ALL
--   SELECT 'wiki',                    0.6,         'editable, lower trust'               UNION ALL
--   SELECT 'archive',                 0.3,         'historical, may be superseded'
-- ) S USING (domain)
-- WHEN MATCHED THEN UPDATE SET weight = S.weight, notes = S.notes
-- WHEN NOT MATCHED THEN INSERT (domain, weight, notes) VALUES (S.domain, S.weight, S.notes);
