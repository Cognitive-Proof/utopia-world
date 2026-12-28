#!/usr/bin/env bash
# Deploys https://verify.utopia-world.dev to Cloud Run: the Utopia Verifier's page (utopia-verifier) in front of the credential
# checks (Cognitive-Proof/credential-verifying-service, with its config/verifier.utopia.yaml).
#
#   deploy/verify/deploy.sh [path to a credential-verifying-service checkout]
#
# Utopia ID, the hospital, the store and the delegation service call the checks, so a new version starts without traffic, and
# gets it only once the page and the checks answer. Builds from the sibling checkouts' committed HEADs (context.sh, which also
# says which checkout the checks come from). It keeps no state and needs no secrets: contexts, shapes and the Utopia root are
# pinned in the checks' config; DID documents and TRQP answers are fetched per request. Safe to re-run. Scales to zero.
set -euo pipefail

PROJECT=utopia-world-identity
REGION=us-central1
SERVICE=utopia-verify
DOMAIN=verify.utopia-world.dev
REPO=utopia
SA=utopia-verify-runtime
SA_EMAIL=${SA}@${PROJECT}.iam.gserviceaccount.com
HERE=$(cd "$(dirname "$0")" && pwd)

gc() { gcloud --project "$PROJECT" --quiet "$@"; }

echo "== Image"
if [ -n "$(git -C "$HERE" status --porcelain -- .)" ]; then
  echo "deploy/verify has uncommitted changes; commit them first" >&2
  exit 1
fi
CTX=$(mktemp -d); trap 'rm -rf "$CTX"' EXIT
COMMITS=$("$HERE/context.sh" "$CTX" "$@")
echo "$COMMITS"
COMMIT=$(echo "$COMMITS" | sed -n 's/^utopia-verifier=\([0-9a-f]*\).*/\1/p')
CHECKS=$(echo "$COMMITS" | sed -n 's/^credential-verifying-service=\([0-9a-f]*\).*/\1/p')
# The repos change apart, so the tag is of them all, and of what puts them together
TAG=$( (echo "$COMMITS"; cat "$HERE/Dockerfile" "$HERE/front.mjs") | openssl dgst -sha256 | sed 's/.*= *//' | cut -c1-12)
IMAGE=${REGION}-docker.pkg.dev/${PROJECT}/${REPO}/verify:${COMMIT}-${TAG}
if ! gc artifacts docker images describe "$IMAGE" >/dev/null 2>&1; then
  gc builds submit "$CTX" --region "$REGION" --config "$HERE/../cloudbuild.yaml" --substitutions "_IMAGE=$IMAGE"
fi
DIGEST=$(gc artifacts docker images describe "$IMAGE" --format 'value(image_summary.digest)')
echo "image $IMAGE@$DIGEST"

echo "== Service account"
# No roles: it only makes outgoing HTTPS requests (DID documents, TRQP).
gc iam service-accounts describe "$SA_EMAIL" >/dev/null 2>&1 ||
  gc iam service-accounts create "$SA" --display-name "Utopia Verifier (Cloud Run)"

echo "== Cloud Run"
# There is no traffic to hold back on the first deployment
FIRST=(); gc run services describe "$SERVICE" --region "$REGION" >/dev/null 2>&1 && FIRST=(--no-traffic)
gc run deploy "$SERVICE" \
  --region "$REGION" \
  --image "${IMAGE%:*}@${DIGEST}" \
  --service-account "$SA_EMAIL" \
  --no-invoker-iam-check \
  --port 8080 \
  --cpu 1 --memory 1Gi \
  --min-instances 0 --max-instances 2 \
  --cpu-throttling \
  --set-env-vars "VERIFIER_CONFIG=config/verifier.utopia.yaml" \
  --labels "app=utopia-world,service=verify,commit=${COMMIT},checks=${CHECKS}" \
  --tag next ${FIRST[@]+"${FIRST[@]}"}

echo "== Check it, then give it the traffic"
NEXT=$(gc run services describe "$SERVICE" --region "$REGION" --format json |
  python3 -c 'import json,sys; print(next(t["url"] for t in json.load(sys.stdin)["status"]["traffic"] if t.get("tag") == "next"))')
answers() { # path, text the answer must have, more for curl
  curl -sS -f -m 60 "${@:3}" "$NEXT$1" | grep -- "$2" >/dev/null || { echo "$NEXT$1 doesn't answer as it should; the traffic stays where it was" >&2; exit 1; }
}
answers / '<title>Utopia Verifier</title>'
answers /health '"status":"ok"'
answers /credential-types 'CitizenCard/v1'
answers /verify '"verified":false' -H 'content-type: application/json' -d '{"jwt":"e30.e30.e30"}'
gc run services update-traffic "$SERVICE" --region "$REGION" --to-latest

echo "== Domain mapping"
# DNS (Cloudflare, DNS only): verify CNAME ghs.googlehosted.com.
gc beta run domain-mappings describe --domain "$DOMAIN" --region "$REGION" >/dev/null 2>&1 ||
  gc beta run domain-mappings create --service "$SERVICE" --domain "$DOMAIN" --region "$REGION"

URL=$(gc run services describe "$SERVICE" --region "$REGION" --format 'value(status.url)')
echo "== Deployed: $URL (https://$DOMAIN)"
