-- Extract text from every PDF/HTML/DOCX in the object table via Gemini.
-- The (text, ref) tuple in `prompt` is the multimodal shape: text instruction
-- + ObjectRef. Gemini reads file bytes for the ref.
CREATE OR REPLACE TABLE `${PROJECT_ID}.${DATASET}.raw_documents`
PARTITION BY DATE(ingested_at) AS
SELECT
  uri AS doc_id,
  updated AS source_updated_at,
  extracted.result AS raw_text,
  CURRENT_TIMESTAMP() AS ingested_at
FROM `${PROJECT_ID}.${DATASET}.pdf_objects`,
UNNEST([AI.GENERATE(
  prompt => (
    'Extract all readable text. Preserve headings, paragraphs, and tables as markdown. '
    'No commentary, no preamble — return only the document text.',
    ref
  ),
  connection_id => '${CONNECTION_FQN}',
  endpoint => '${GEN_MODEL}',
  model_params => JSON '{"temperature": 0.0, "max_output_tokens": 8192}'
)]) AS extracted
WHERE extracted.result IS NOT NULL;
