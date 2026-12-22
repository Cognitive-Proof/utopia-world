#!/usr/bin/env bash
# Deploys the Utopia Verifier (Cognitive-Proof/credential-verifying-service) to Cloud Run at
# https://verify.utopia-world.dev, with its config/verifier.utopia.yaml.
#
#   deploy/verify/deploy.sh [path to a credential-verifying-service checkout]
#
# Builds the checkout (default: the sibling ../credential-verifying-service) at its committed HEAD (git archive, so nothing
# uncommitted goes in). It keeps no state and needs no secrets: contexts, shapes and the Utopia root are pinned
# in its config; DID documents and TRQP answers are fetched per request. Safe to re-run. Scales to zero.
set -euo pipefail

PROJECT=utopia-world-identity
REGION=us-central1
SERVICE=utopia-verify
DOMAIN=verify.utopia-world.dev
REPO=utopia
SA=utopia-verify-runtime
SA_EMAIL=${SA}@${PROJECT}.iam.gserviceaccount.com
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=${1:-$(cd "$HERE/../../../credential-verifying-service" && pwd)}

gc() { gcloud --project "$PROJECT" --quiet "$@"; }

echo "== Image"
if [ -n "$(git -C "$SRC" status --porcelain --untracked-files=no)" ]; then
  echo "$SRC has uncommitted changes; commit them first" >&2
  exit 1
fi
COMMIT=$(git -C "$SRC" rev-parse --short=12 HEAD)
echo "credential-verifying-service=$COMMIT ($(git -C "$SRC" branch --show-current))"
IMAGE=${REGION}-docker.pkg.dev/${PROJECT}/${REPO}/verify:${COMMIT}
if ! gc artifacts docker images describe "$IMAGE" >/dev/null 2>&1; then
  CTX=$(mktemp -d); trap 'rm -rf "$CTX"' EXIT
  git -C "$SRC" archive HEAD | tar -x -C "$CTX"
  gc builds submit "$CTX" --region "$REGION" --config "$HERE/../cloudbuild.yaml" --substitutions "_IMAGE=$IMAGE"
fi
DIGEST=$(gc artifacts docker images describe "$IMAGE" --format 'value(image_summary.digest)')
echo "image $IMAGE@$DIGEST"

echo "== Service account"
# No roles: it only makes outgoing HTTPS requests (DID documents, TRQP).
gc iam service-accounts describe "$SA_EMAIL" >/dev/null 2>&1 ||
  gc iam service-accounts create "$SA" --display-name "Utopia Verifier (Cloud Run)"

echo "== Cloud Run"
gc run deploy "$SERVICE" \
  --region "$REGION" \
  --image "${IMAGE%:*}@${DIGEST}" \
  --service-account "$SA_EMAIL" \
  --no-invoker-iam-check \
  --port 8080 \
  --cpu 1 --memory 512Mi \
  --min-instances 0 --max-instances 2 \
  --cpu-throttling \
  --set-env-vars "VERIFIER_CONFIG=config/verifier.utopia.yaml" \
  --labels "app=utopia-world,service=verify,commit=${COMMIT}"

echo "== Domain mapping"
# DNS (Cloudflare, DNS only): verify CNAME ghs.googlehosted.com.
gc beta run domain-mappings describe --domain "$DOMAIN" --region "$REGION" >/dev/null 2>&1 ||
  gc beta run domain-mappings create --service "$SERVICE" --domain "$DOMAIN" --region "$REGION"

URL=$(gc run services describe "$SERVICE" --region "$REGION" --format 'value(status.url)')
echo "== Deployed: $URL (https://$DOMAIN)"
