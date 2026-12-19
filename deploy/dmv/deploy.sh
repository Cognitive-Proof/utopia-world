#!/usr/bin/env bash
# Deploys the Utopia Ministry of Transportation (utopia-dmv) to Cloud Run.
#
#   deploy/dmv/deploy.sh [path to a utopia-dmv checkout]
#
# Safe to re-run. Builds the checkout's HEAD with Cloud Build (the CA's deploy
# script sets up the builder account and the Artifact Registry repository).
#
# Secrets it expects in Secret Manager (made with utopia-dmv's scripts/make-pki.ts):
#   utopia-dmv-iaca-cert   IACA certificate (also pki/utopia-dmv-iaca.pem)
#   utopia-dmv-ds-cert     document signer certificate
#   utopia-dmv-ds-key      document signer key
#   utopia-dmv-wallet-key  encrypts the Askar store
# utopia-dmv-iaca-key is not mounted: it's only for making the next document signer.
set -euo pipefail

PROJECT=utopia-world-identity
REGION=us-central1
SERVICE=utopia-dmv
DOMAIN=dmv.utopia-world.dev
REPO=utopia
SA=utopia-dmv-runtime
SA_EMAIL=${SA}@${PROJECT}.iam.gserviceaccount.com
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=${1:-$(cd "$HERE/../../../utopia-dmv" && pwd)}

gc() { gcloud --project "$PROJECT" --quiet "$@"; }
# A new service account takes a little while to show up in IAM.
retry() { for i in 1 2 3 4 5 6 7 8; do "$@" && return 0; echo "  retrying in 10s"; sleep 10; done; return 1; }

echo "== Image"
if [ -n "$(git -C "$SRC" status --porcelain)" ]; then
  echo "$SRC has uncommitted changes; commit them first" >&2
  exit 1
fi
COMMIT=$(git -C "$SRC" rev-parse --short=12 HEAD)
IMAGE=${REGION}-docker.pkg.dev/${PROJECT}/${REPO}/utopia-dmv:${COMMIT}
if ! gc artifacts docker images describe "$IMAGE" >/dev/null 2>&1; then
  gc builds submit "$SRC" --region "$REGION" --config "$HERE/../cloudbuild.yaml" --substitutions "_IMAGE=$IMAGE"
fi
DIGEST=$(gc artifacts docker images describe "$IMAGE" --format 'value(image_summary.digest)')
echo "image $IMAGE@$DIGEST"

echo "== Service account"
gc iam service-accounts describe "$SA_EMAIL" >/dev/null 2>&1 ||
  gc iam service-accounts create "$SA" --display-name "Utopia DMV (Cloud Run)"
for s in utopia-dmv-iaca-cert utopia-dmv-ds-cert utopia-dmv-ds-key utopia-dmv-wallet-key; do
  retry gc secrets add-iam-policy-binding "$s" --member "serviceAccount:$SA_EMAIL" \
    --role roles/secretmanager.secretAccessor >/dev/null
done

echo "== Cloud Run"
# One warm instance: an issuance session lives in this instance's Askar store
# (in memory, /tmp) from the offer until the wallet collects the licence. CPU
# only during requests. Public through --no-invoker-iam-check.
gc run deploy "$SERVICE" \
  --region "$REGION" \
  --image "${IMAGE%:*}@${DIGEST}" \
  --service-account "$SA_EMAIL" \
  --no-invoker-iam-check \
  --port 3000 \
  --cpu 1 --memory 1Gi \
  --min-instances 1 --max-instances 1 \
  --cpu-throttling \
  --execution-environment gen2 \
  --set-env-vars "PUBLIC_URL=https://${DOMAIN},DATA_DIR=/tmp/data,IACA_CERT=/secrets/iaca/iaca.pem,DS_CERT=/secrets/ds/ds.pem,DS_KEY=/secrets/ds-key/ds.key,CREDO_LOG=Warn" \
  --set-secrets "WALLET_KEY=utopia-dmv-wallet-key:latest,/secrets/iaca/iaca.pem=utopia-dmv-iaca-cert:latest,/secrets/ds/ds.pem=utopia-dmv-ds-cert:latest,/secrets/ds-key/ds.key=utopia-dmv-ds-key:latest" \
  --labels "app=utopia-world,service=dmv,commit=${COMMIT}"

echo "== Domain mapping"
# DNS (Cloudflare, DNS only): dmv CNAME ghs.googlehosted.com.
gc beta run domain-mappings describe --domain "$DOMAIN" --region "$REGION" >/dev/null 2>&1 ||
  gc beta run domain-mappings create --service "$SERVICE" --domain "$DOMAIN" --region "$REGION"

URL=$(gc run services describe "$SERVICE" --region "$REGION" --format 'value(status.url)')
echo "== Deployed: $URL (https://$DOMAIN)"
