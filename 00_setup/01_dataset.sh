#!/usr/bin/env bash
# Create the BQ dataset if it doesn't already exist.
set -euo pipefail
: "${PROJECT_ID:?}" "${DATASET:?}" "${LOCATION:?}"

if bq --project_id="$PROJECT_ID" ls -d --filter="datasetId:${DATASET}" 2>/dev/null | grep -q "${DATASET}"; then
  echo "dataset ${PROJECT_ID}:${DATASET} already exists"
else
  bq --project_id="$PROJECT_ID" --location="$LOCATION" mk -d "${DATASET}"
fi
