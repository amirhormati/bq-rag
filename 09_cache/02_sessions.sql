-- Conversation history. The procedure pulls the last 4 turns for the active session
-- and prepends them to the prompt as "Prior conversation:". The application is
-- responsible for INSERTing the user query and the model's answer after each call.
CREATE TABLE IF NOT EXISTS `${PROJECT_ID}.${DATASET}.sessions` (
  session_id STRING NOT NULL,
  ts         TIMESTAMP NOT NULL,
  role       STRING NOT NULL,    -- 'user' | 'assistant'
  content    STRING NOT NULL
)
PARTITION BY DATE(ts)
CLUSTER BY session_id;
