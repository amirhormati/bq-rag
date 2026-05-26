-- Rolling 1-hour faithfulness. Schedule this as a BQ scheduled query, e.g.:
--
--   bq query --use_legacy_sql=false --display_name='rag-rolling-faithfulness' \
--     --schedule='every 5 minutes' --destination_table='${DATASET}.rolling_faithfulness' \
--     --replace=false --append_table=true \
--     < 02_rolling_faithfulness.sql
--
-- Then a Cloud Monitoring alerting policy on rolling_faithfulness.faithfulness_1h < 0.75.
CREATE TABLE IF NOT EXISTS `${PROJECT_ID}.${DATASET}.rolling_faithfulness` (
  computed_at      TIMESTAMP NOT NULL,
  window_start     TIMESTAMP NOT NULL,
  window_end       TIMESTAMP NOT NULL,
  faithfulness_1h  FLOAT64,
  num_queries      INT64,
  num_low          INT64
)
PARTITION BY DATE(computed_at);

-- The scheduled query body: append one row per run.
INSERT INTO `${PROJECT_ID}.${DATASET}.rolling_faithfulness` (
  computed_at, window_start, window_end, faithfulness_1h, num_queries, num_low
)
SELECT
  CURRENT_TIMESTAMP() AS computed_at,
  TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 1 HOUR) AS window_start,
  CURRENT_TIMESTAMP() AS window_end,
  AVG(faithfulness) AS faithfulness_1h,
  COUNT(*) AS num_queries,
  COUNTIF(faithfulness < ${FAITHFULNESS_THRESHOLD}) AS num_low
FROM `${PROJECT_ID}.${DATASET}.eval_log`
WHERE ts >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 1 HOUR)
  AND faithfulness IS NOT NULL;
