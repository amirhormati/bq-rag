#!/usr/bin/env bash
# Copy to config.sh and fill in. `source` before running run.sh.
# All .sql files use envsubst against these variables.

export PROJECT_ID="your-gcp-project"
export REGION="us"                              # multi-region; lowercase for connection IDs
export LOCATION="US"                            # dataset location; uppercase
export DATASET="rag"
export GCS_BUCKET="my-rag-docs"                 # without gs:// prefix
export CONNECTION_ID="vertex_conn"              # short name
export CONNECTION_FQN="${PROJECT_ID}.${REGION}.${CONNECTION_ID}"

# Models — change endpoints to track current GA names.
export EMBED_MODEL="gemini-embedding-001"
export GEN_MODEL="gemini-2.5-flash"
export EMBED_DIM=1536                           # output_dimensionality for ML.GENERATE_EMBEDDING

# Retrieval tuning
export ALPHA="0.5"                              # vector/BM25 fusion weight
export TOP_K_CANDIDATES=30                      # before rerank
export TOP_K_FINAL=5                            # after rerank → into prompt
export CONFIDENCE_THRESHOLD="0.65"
export FAITHFULNESS_THRESHOLD="0.80"
