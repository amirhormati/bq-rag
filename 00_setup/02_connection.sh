#!/usr/bin/env bash
# Create a Cloud Resource connection for BQ → Vertex AI / GCS, and grant the
# connection's service account the IAM roles it needs.
set -euo pipefail
: "${PROJECT_ID:?}" "${REGION:?}" "${CONNECTION_ID:?}" "${GCS_BUCKET:?}"

if bq --project_id="$PROJECT_ID" show --connection --location="$REGION" "$CONNECTION_ID" >/dev/null 2>&1; then
  echo "connection ${PROJECT_ID}.${REGION}.${CONNECTION_ID} already exists"
else
  bq --project_id="$PROJECT_ID" mk --connection \
    --location="$REGION" \
    --connection_type=CLOUD_RESOURCE \
    "$CONNECTION_ID"
fi

SA=$(bq --project_id="$PROJECT_ID" show --format=json --connection \
       --location="$REGION" "$CONNECTION_ID" | \
     python3 -c 'import json,sys; print(json.load(sys.stdin)["cloudResource"]["serviceAccountId"])')

echo "granting roles to ${SA}"
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
  --member="serviceAccount:${SA}" --role="roles/aiplatform.user" --condition=None --quiet
gcloud storage buckets add-iam-policy-binding "gs://${GCS_BUCKET}" \
  --member="serviceAccount:${SA}" --role="roles/storage.objectViewer" --condition=None --quiet
