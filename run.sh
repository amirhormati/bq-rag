#!/usr/bin/env bash
# Run all SQL in order. Idempotent (every CREATE is CREATE OR REPLACE except eval_log/cache which use CREATE TABLE IF NOT EXISTS).
# Usage: source config.sh && ./run.sh [step]
# step: setup | ingest | retrieve | procedure | eval | cache | trace | verify | all (default)

set -euo pipefail

: "${PROJECT_ID:?source config.sh first}"
: "${CONNECTION_FQN:?source config.sh first}"

STEP="${1:-all}"
ROOT="$(cd "$(dirname "$0")" && pwd)"

run_sql() {
  local file="$1"
  echo "── $file"
  envsubst < "$file" | bq query \
    --project_id="$PROJECT_ID" --location="$LOCATION" \
    --use_legacy_sql=false --format=none
}

run_sh() {
  local file="$1"
  echo "── $file"
  bash "$file"
}

case "$STEP" in
  setup|all)
    run_sh  "$ROOT/00_setup/01_dataset.sh"
    run_sh  "$ROOT/00_setup/02_connection.sh"
    run_sql "$ROOT/00_setup/03_remote_models.sql"
    run_sql "$ROOT/00_setup/04_object_table.sql"
    [[ "$STEP" != "all" ]] && exit 0
    ;;&
  ingest|all)
    run_sql "$ROOT/01_ingest/01_raw_documents.sql"
    run_sql "$ROOT/01_ingest/02_documents.sql"
    run_sql "$ROOT/01_ingest/03_chunks.sql"
    [[ "$STEP" != "all" ]] && exit 0
    ;;&
  retrieve|all)
    run_sql "$ROOT/02_retrieve/01_chunks_embedded.sql"
    run_sql "$ROOT/02_retrieve/02_vector_index.sql"
    run_sql "$ROOT/02_retrieve/03_bm25_stats.sql"
    run_sql "$ROOT/02_retrieve/04_search_index.sql"
    run_sql "$ROOT/02_retrieve/05_hybrid_retrieve.sql"
    [[ "$STEP" != "all" ]] && exit 0
    ;;&
  procedure|all)
    run_sql "$ROOT/03_07_procedure/01_source_authority.sql"
    run_sql "$ROOT/03_07_procedure/02_retrieve_and_answer.sql"
    [[ "$STEP" != "all" ]] && exit 0
    ;;&
  eval|all)
    run_sql "$ROOT/08_eval/01_eval_log.sql"
    run_sql "$ROOT/08_eval/02_rolling_faithfulness.sql"
    [[ "$STEP" != "all" ]] && exit 0
    ;;&
  cache|all)
    run_sql "$ROOT/09_cache/01_query_cache.sql"
    run_sql "$ROOT/09_cache/02_sessions.sql"
    run_sql "$ROOT/09_cache/03_corrections.sql"
    [[ "$STEP" != "all" ]] && exit 0
    ;;&
  trace|all)
    run_sql "$ROOT/10_trace/01_trace_log.sql"
    ;;
  verify)
    for f in "$ROOT"/verify/*.sql; do run_sql "$f"; done
    ;;
  *)
    echo "unknown step: $STEP" >&2; exit 1 ;;
esac

echo "done."
