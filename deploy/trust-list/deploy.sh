#!/usr/bin/env bash
# Deploys the server for Utopia's trust lists (services/trust-list) to Cloud Run at https://trust.utopia-world.dev.
#
#   deploy/trust-list/deploy.sh
#
# The lists themselves are published by `python -m trustlist.publish` (trust-list/README.md), never by this. Safe to
# re-run. Makes, if missing:
#   - the private bucket utopia-world-trust-list, which keeps replaced and deleted files
#   - the service account utopia-trust-list-runtime, which can only read that bucket
set -euo pipefail

PROJECT=utopia-world-identity
REGION=us-central1
SERVICE=utopia-trust-list
DOMAIN=trust.utopia-world.dev
BUCKET=utopia-world-trust-list
REPO=utopia
SA=utopia-trust-list-runtime
SA_EMAIL=${SA}@${PROJECT}.iam.gserviceaccount.com
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../services/trust-list" && pwd)

gc() { gcloud --project "$PROJECT" --quiet "$@"; }
# A new service account takes a little while to show up in IAM.
retry() { for i in 1 2 3 4 5 6 7 8; do "$@" && return 0; echo "  retrying in 10s"; sleep 10; done; return 1; }

echo "== Bucket"
gc storage buckets describe "gs://$BUCKET" >/dev/null 2>&1 ||
  gc storage buckets create "gs://$BUCKET" --location "$REGION" --uniform-bucket-level-access \
    --public-access-prevention
gc storage buckets update "gs://$BUCKET" --versioning

echo "== Image"
if [ -n "$(git -C "$SRC" status --porcelain -- .)" ]; then
  echo "$SRC has uncommitted changes; commit them first" >&2
  exit 1
fi
COMMIT=$(git -C "$SRC" log -1 --format=%h --abbrev=12 -- .)
IMAGE=${REGION}-docker.pkg.dev/${PROJECT}/${REPO}/utopia-trust-list:${COMMIT}
if ! gc artifacts docker images describe "$IMAGE" >/dev/null 2>&1; then
  gc builds submit "$SRC" --region "$REGION" --config "$HERE/../cloudbuild.yaml" --substitutions "_IMAGE=$IMAGE"
fi
DIGEST=$(gc artifacts docker images describe "$IMAGE" --format 'value(image_summary.digest)')
echo "image $IMAGE@$DIGEST"

echo "== Service account"
gc iam service-accounts describe "$SA_EMAIL" >/dev/null 2>&1 ||
  gc iam service-accounts create "$SA" --display-name "Utopia trust list server (Cloud Run)"
retry gc storage buckets add-iam-policy-binding "gs://$BUCKET" --member "serviceAccount:$SA_EMAIL" \
  --role roles/storage.objectViewer >/dev/null

echo "== Cloud Run"
gc run deploy "$SERVICE" \
  --region "$REGION" \
  --image "${IMAGE%:*}@${DIGEST}" \
  --service-account "$SA_EMAIL" \
  --no-invoker-iam-check \
  --port 8080 \
  --cpu 1 --memory 256Mi \
  --min-instances 0 --max-instances 3 \
  --set-env-vars "BUCKET=${BUCKET}" \
  --labels "app=utopia-world,service=trust-list,commit=${COMMIT}"

echo "== Domain mapping"
# DNS (Cloudflare, DNS only): trust CNAME ghs.googlehosted.com.
gc beta run domain-mappings describe --domain "$DOMAIN" --region "$REGION" >/dev/null 2>&1 ||
  gc beta run domain-mappings create --service "$SERVICE" --domain "$DOMAIN" --region "$REGION"

URL=$(gc run services describe "$SERVICE" --region "$REGION" --format 'value(status.url)')
echo "== Deployed: $URL (https://$DOMAIN)"
