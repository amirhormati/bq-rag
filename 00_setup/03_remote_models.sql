-- Remote model for embeddings. Required by ML.GENERATE_EMBEDDING.
CREATE OR REPLACE MODEL `${PROJECT_ID}.${DATASET}.embedder`
REMOTE WITH CONNECTION `${CONNECTION_FQN}`
OPTIONS (endpoint = '${EMBED_MODEL}');

-- Optional shorthand for AI.* calls. AI.GENERATE/SCORE/BOOL/TABLE can also take
-- connection_id + endpoint inline, but referencing a model is cleaner if you
-- want to swap the model in one place.
CREATE OR REPLACE MODEL `${PROJECT_ID}.${DATASET}.gemini_flash`
REMOTE WITH CONNECTION `${CONNECTION_FQN}`
OPTIONS (endpoint = '${GEN_MODEL}');
