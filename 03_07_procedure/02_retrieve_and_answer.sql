-- Main RAG entry point. Wraps Steps 3-7 + cache + logging.
-- Call shape:
--   CALL `${PROJECT_ID}.${DATASET}.retrieve_and_answer`(
--     'your question', 'session-id',
--     NULL, NULL, NULL, NULL, NULL  -- OUT params
--   );
--
-- Pipeline inside:
--   cache lookup → embed query → hybrid_retrieve TVF → AI.SCORE rerank
--   → confidence gate (drops to "Insufficient information." if max < threshold)
--   → AI.GENERATE constrained answer with [Source N] citations
--   → AI.GENERATE_TABLE claim extraction → AI.GENERATE_BOOL grounding
--   → write trace_log, eval_log; cache only when faithfulness passes.
CREATE OR REPLACE PROCEDURE `${PROJECT_ID}.${DATASET}.retrieve_and_answer`(
  IN  p_query_text  STRING,
  IN  p_session_id  STRING,
  OUT o_answer       STRING,
  OUT o_citations    JSON,
  OUT o_confidence   FLOAT64,
  OUT o_faithfulness FLOAT64,
  OUT o_warning      STRING
)
BEGIN
  DECLARE v_query_id        STRING DEFAULT GENERATE_UUID();
  DECLARE v_key_hash        STRING;
  DECLARE v_cache_hit       BOOL DEFAULT FALSE;
  DECLARE v_query_embedding ARRAY<FLOAT64>;
  DECLARE v_max_conf        FLOAT64 DEFAULT 0.0;
  DECLARE v_num_candidates  INT64 DEFAULT 0;
  DECLARE v_context         STRING DEFAULT '';
  DECLARE v_prior_turns     STRING DEFAULT '';
  DECLARE v_unsupported     ARRAY<STRING> DEFAULT [];
  DECLARE v_prompt          STRING DEFAULT '';
  DECLARE t0 TIMESTAMP DEFAULT CURRENT_TIMESTAMP();
  DECLARE t1 TIMESTAMP DEFAULT CURRENT_TIMESTAMP();
  DECLARE t2 TIMESTAMP DEFAULT CURRENT_TIMESTAMP();
  DECLARE t3 TIMESTAMP DEFAULT CURRENT_TIMESTAMP();
  DECLARE t4 TIMESTAMP DEFAULT CURRENT_TIMESTAMP();

  SET v_key_hash = TO_HEX(SHA256(
    CONCAT(p_query_text, '|', '${GEN_MODEL}', '|alpha=', '${ALPHA}', '|topk=', CAST(${TOP_K_FINAL} AS STRING))
  ));

  ----------------------------------------------------------------------
  -- Step 9a: exact-key cache lookup
  ----------------------------------------------------------------------
  IF (SELECT COUNT(*)
        FROM `${PROJECT_ID}.${DATASET}.query_cache`
       WHERE cache_key = v_key_hash AND ttl_until > CURRENT_TIMESTAMP()) > 0 THEN

    SET v_cache_hit = TRUE;
    SET (o_answer, o_citations) = (
      SELECT AS STRUCT answer, citations
      FROM `${PROJECT_ID}.${DATASET}.query_cache`
      WHERE cache_key = v_key_hash
      ORDER BY created_at DESC
      LIMIT 1
    );
    SET o_confidence   = 1.0;
    SET o_faithfulness = 1.0;
    SET o_warning      = NULL;

  ELSE
    ----------------------------------------------------------------------
    -- Embed query (asymmetric: RETRIEVAL_QUERY task type)
    ----------------------------------------------------------------------
    SET v_query_embedding = (
      SELECT ml_generate_embedding_result
      FROM ML.GENERATE_EMBEDDING(
        MODEL `${PROJECT_ID}.${DATASET}.embedder`,
        (SELECT p_query_text AS content),
        STRUCT(
          TRUE AS flatten_json_output,
          'RETRIEVAL_QUERY' AS task_type,
          ${EMBED_DIM} AS output_dimensionality
        )
      )
      LIMIT 1
    );

    ----------------------------------------------------------------------
    -- Step 2: hybrid retrieve (vector ∪ BM25, fused)
    ----------------------------------------------------------------------
    CREATE OR REPLACE TEMP TABLE candidates AS
    SELECT * FROM `${PROJECT_ID}.${DATASET}.hybrid_retrieve`(
      p_query_text, v_query_embedding, ${ALPHA}, ${TOP_K_CANDIDATES}
    );

    SET t1 = CURRENT_TIMESTAMP();
    SET v_num_candidates = (SELECT COUNT(*) FROM candidates);

    ----------------------------------------------------------------------
    -- Step 3: Stage-2 rerank with AI.SCORE
    ----------------------------------------------------------------------
    CREATE OR REPLACE TEMP TABLE reranked AS
    SELECT
      chunk_id, doc_id, chunk_text, domain, source_updated_at,
      AI.SCORE(
        (FORMAT(
          'Rate from 0 to 1 how directly this passage answers the question. '
          'Return only a number.\n\nQuestion: %s\n\nPassage: %s',
          p_query_text, chunk_text)),
        connection_id => '${CONNECTION_FQN}',
        endpoint => '${GEN_MODEL}'
      ).result AS rerank_score
    FROM candidates
    ORDER BY rerank_score DESC
    LIMIT ${TOP_K_FINAL};

    SET t2 = CURRENT_TIMESTAMP();

    ----------------------------------------------------------------------
    -- Step 4: confidence gate (weighted: retrieval/freshness/authority/agreement)
    ----------------------------------------------------------------------
    CREATE OR REPLACE TEMP TABLE filtered AS
    WITH scored AS (
      SELECT
        r.*,
        r.rerank_score AS s_retrieval,
        EXP(-DATE_DIFF(CURRENT_DATE(), DATE(r.source_updated_at), YEAR) / 2.0) AS s_freshness,
        IFNULL(a.weight, 0.5) AS s_authority,
        COUNT(*) OVER (PARTITION BY r.doc_id) / COUNT(*) OVER () AS s_agreement
      FROM reranked r
      LEFT JOIN `${PROJECT_ID}.${DATASET}.source_authority` a USING (domain)
    )
    SELECT
      *,
      0.5 * s_retrieval
        + 0.2 * s_freshness
        + 0.2 * s_authority
        + 0.1 * s_agreement AS chunk_confidence
    FROM scored;

    SET v_max_conf = (SELECT IFNULL(MAX(chunk_confidence), 0) FROM filtered);

    IF v_max_conf < ${CONFIDENCE_THRESHOLD} THEN
      SET o_answer       = 'Insufficient information.';
      SET o_citations    = JSON '[]';
      SET o_confidence   = v_max_conf;
      SET o_faithfulness = NULL;
      SET o_warning      = 'below_confidence_threshold';
    ELSE
      ----------------------------------------------------------------------
      -- Session memory: last 4 turns from this session, oldest first
      ----------------------------------------------------------------------
      SET v_prior_turns = IFNULL((
        SELECT STRING_AGG(FORMAT('%s: %s', role, content), '\n' ORDER BY ts)
        FROM (
          SELECT role, content, ts
          FROM `${PROJECT_ID}.${DATASET}.sessions` s
          WHERE s.session_id = p_session_id
          ORDER BY ts DESC
          LIMIT 4
        )
      ), '');

      ----------------------------------------------------------------------
      -- Step 5+6: build context with [Source N] markers, call AI.GENERATE
      ----------------------------------------------------------------------
      SET (v_context, o_citations) = (
        SELECT AS STRUCT
          STRING_AGG(FORMAT('[Source %d] (%s)\n%s', idx, doc_id, chunk_text),
                     '\n\n' ORDER BY idx) AS context,
          TO_JSON(ARRAY_AGG(STRUCT(
            idx, chunk_id, doc_id, char_offset, rerank_score, chunk_confidence
          ) ORDER BY idx)) AS cites
        FROM (
          SELECT
            ROW_NUMBER() OVER (ORDER BY chunk_confidence DESC) AS idx,
            chunk_id, doc_id, chunk_text, char_offset, rerank_score, chunk_confidence
          FROM filtered
        )
      );

      SET v_prompt = FORMAT("""You answer ONLY from the provided Context. Rules:
1. Use only the Context sections below.
2. Cite every assertion with [Source N].
3. If the answer is not in the Context, reply exactly: "Insufficient information."
4. Do not use prior knowledge. Do not speculate.

Prior conversation:
%s

Question: %s

Context:
%s""", v_prior_turns, p_query_text, v_context);

      SET o_answer = AI.GENERATE(
        prompt => v_prompt,
        connection_id => '${CONNECTION_FQN}',
        endpoint => '${GEN_MODEL}',
        model_params => JSON '{"temperature": 0.0, "max_output_tokens": 2048}'
      ).result;

      SET t3 = CURRENT_TIMESTAMP();

      ----------------------------------------------------------------------
      -- Step 7: hallucination verify (claims + grounding)
      ----------------------------------------------------------------------
      CREATE OR REPLACE TEMP TABLE claims AS
      SELECT claim
      FROM AI.GENERATE_TABLE(
        prompt => FORMAT(
          'Extract every atomic factual claim from this answer as one row each. '
          'Each claim should be a single self-contained sentence.\n\nAnswer:\n%s',
          o_answer),
        connection_id => '${CONNECTION_FQN}',
        endpoint => '${GEN_MODEL}',
        output_schema => 'claim STRING'
      );

      CREATE OR REPLACE TEMP TABLE judged AS
      SELECT
        claim,
        AI.GENERATE_BOOL(
          prompt => FORMAT(
            'Is the following claim directly supported by the context? '
            'Answer YES only if the context literally states or directly implies it.\n\n'
            'Claim: %s\n\nContext:\n%s', claim, v_context),
          connection_id => '${CONNECTION_FQN}',
          endpoint => '${GEN_MODEL}'
        ).result AS grounded
      FROM claims;

      SET o_faithfulness = (SELECT SAFE_DIVIDE(COUNTIF(grounded), COUNT(*)) FROM judged);
      SET v_unsupported  = (SELECT ARRAY_AGG(IF(NOT grounded, claim, NULL) IGNORE NULLS) FROM judged);
      SET o_confidence   = v_max_conf;
      SET o_warning      = IF(o_faithfulness < ${FAITHFULNESS_THRESHOLD}, 'low_faithfulness', NULL);

      SET t4 = CURRENT_TIMESTAMP();

      ----------------------------------------------------------------------
      -- Step 9b: write to cache only when answer passed verification
      ----------------------------------------------------------------------
      IF o_warning IS NULL THEN
        INSERT INTO `${PROJECT_ID}.${DATASET}.query_cache` (
          cache_key, query_text, query_embedding, answer, citations, doc_ids,
          created_at, ttl_until
        )
        SELECT
          v_key_hash, p_query_text, v_query_embedding, o_answer, o_citations,
          ARRAY(SELECT DISTINCT doc_id FROM filtered),
          CURRENT_TIMESTAMP(),
          TIMESTAMP_ADD(CURRENT_TIMESTAMP(), INTERVAL 7 DAY);
      END IF;
    END IF;
  END IF;

  ----------------------------------------------------------------------
  -- Step 8: eval_log row
  ----------------------------------------------------------------------
  INSERT INTO `${PROJECT_ID}.${DATASET}.eval_log` (
    query_id, query_text, ts,
    context_relevance, faithfulness, answer_relevance,
    retrieval_ms, rerank_ms, generate_ms, verify_ms, total_ms,
    cache_hit, num_candidates, max_confidence,
    answer
  )
  VALUES (
    v_query_id, p_query_text, t0,
    NULL,                                                  -- context_relevance: computed offline
    o_faithfulness,
    NULL,                                                  -- answer_relevance: computed offline
    TIMESTAMP_DIFF(t1, t0, MILLISECOND),
    TIMESTAMP_DIFF(t2, t1, MILLISECOND),
    TIMESTAMP_DIFF(t3, t2, MILLISECOND),
    TIMESTAMP_DIFF(t4, t3, MILLISECOND),
    TIMESTAMP_DIFF(CURRENT_TIMESTAMP(), t0, MILLISECOND),
    v_cache_hit, v_num_candidates, v_max_conf,
    o_answer
  );

  ----------------------------------------------------------------------
  -- Step 10: trace_log row (heavier, sample-able)
  ----------------------------------------------------------------------
  INSERT INTO `${PROJECT_ID}.${DATASET}.trace_log` (
    query_id, query_text, session_id, ts,
    prompt, raw_answer, citations, unsupported_claims,
    confidence, faithfulness, warning, cache_hit
  )
  VALUES (
    v_query_id, p_query_text, p_session_id, t0,
    v_prompt, o_answer, o_citations, v_unsupported,
    o_confidence, o_faithfulness, o_warning, v_cache_hit
  );
END;
