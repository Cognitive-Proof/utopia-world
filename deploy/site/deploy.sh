#!/usr/bin/env bash
# Deploys the utopia-world.dev landing page (site/) to Cloud Run.
#
#   deploy/site/deploy.sh
#
# Safe to re-run. Builds this repo's HEAD with Cloud Build (the CA's deploy
# script sets up the builder account and the Artifact Registry repository).
set -euo pipefail

PROJECT=utopia-world-identity
REGION=us-central1
SERVICE=utopia-site
DOMAIN=utopia-world.dev
REPO=utopia
SA=utopia-site-runtime
SA_EMAIL=${SA}@${PROJECT}.iam.gserviceaccount.com
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)

gc() { gcloud --project "$PROJECT" --quiet "$@"; }

echo "== Image"
if [ -n "$(git -C "$ROOT" status --porcelain -- site pki deploy)" ]; then
  echo "site/, pki/ or deploy/ has uncommitted changes; commit them first" >&2
  exit 1
fi
COMMIT=$(git -C "$ROOT" rev-parse --short=12 HEAD)
IMAGE=${REGION}-docker.pkg.dev/${PROJECT}/${REPO}/utopia-site:${COMMIT}
if ! gc artifacts docker images describe "$IMAGE" >/dev/null 2>&1; then
  gc builds submit "$ROOT" --region "$REGION" --config "$HERE/../cloudbuild.yaml" \
    --substitutions "_IMAGE=$IMAGE,_DOCKERFILE=site/Dockerfile"
fi
DIGEST=$(gc artifacts docker images describe "$IMAGE" --format 'value(image_summary.digest)')
echo "image $IMAGE@$DIGEST"

echo "== Service account"
# No roles: the page only serves static files.
gc iam service-accounts describe "$SA_EMAIL" >/dev/null 2>&1 ||
  gc iam service-accounts create "$SA" --display-name "Utopia landing page (Cloud Run)"

echo "== Cloud Run"
# Static files: scales to zero. Public through --no-invoker-iam-check (the org
# forbids allUsers).
gc run deploy "$SERVICE" \
  --region "$REGION" \
  --image "${IMAGE%:*}@${DIGEST}" \
  --service-account "$SA_EMAIL" \
  --no-invoker-iam-check \
  --port 8080 \
  --cpu 1 --memory 256Mi \
  --min-instances 0 --max-instances 3 \
  --labels "app=utopia-world,service=site,commit=${COMMIT}"

echo "== Domain mapping"
# DNS (Cloudflare, DNS only): the A and AAAA records the mapping lists.
gc beta run domain-mappings describe --domain "$DOMAIN" --region "$REGION" >/dev/null 2>&1 ||
  gc beta run domain-mappings create --service "$SERVICE" --domain "$DOMAIN" --region "$REGION"

URL=$(gc run services describe "$SERVICE" --region "$REGION" --format 'value(status.url)')
echo "== Deployed: $URL (https://$DOMAIN)"
