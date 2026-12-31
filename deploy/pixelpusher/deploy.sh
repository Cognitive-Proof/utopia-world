#!/usr/bin/env bash
# Deploys PixelPusher (Cognitive-Proof/utopia-pixelpusher), the pixel-art editor with C2PA exports, to
# Cloud Run at https://pixelpusher.utopia-world.dev.
#
#   deploy/pixelpusher/deploy.sh
#
# GH=<folder> names the folder with the sibling checkouts, if this one isn't beside them (a worktree).
#
# It keeps a copy of both of the CA's revocation lists, its issuing CA's (/crl) and the root's (/root.crl), read anew
# at each sign-off. A CA without an issuing CA has no /root.crl: its /crl is the root's, and that is enough.
#
# Builds from the sibling checkouts' committed HEADs (context.sh). Safe to re-run. Makes, if missing, the secrets:
#   - pixelpusher-claim-key and pixelpusher-claim-chain, its C2PA claim signer (../claim.sh)
#   - utopia-c2pa-root (the Utopia C2PA root, public), which it checks claim signatures against
#   - pixelpusher-service-ed25519, pixelpusher-service-x25519: the keys of did:web:pixelpusher.utopia-world.dev,
#     from utopia-pixelpusher/pki (made by its scripts/make-pki.sh)
# and uses utopia-cawg-root (made by deploy/type-o) as the wallets' trust root. The built-in test wallet is
# off: its certificate is from PixelPusher's own test root, not Utopia's.
#
# Sessions live in memory and the page follows them by server-sent events: one instance, session
# affinity, CPU always allocated while it runs. It still scales to zero.
set -euo pipefail

PROJECT=utopia-world-identity
REGION=us-central1
SERVICE=utopia-pixelpusher
DOMAIN=pixelpusher.utopia-world.dev
REPO=utopia
SA=utopia-pixelpusher-runtime
SA_EMAIL=${SA}@${PROJECT}.iam.gserviceaccount.com
HERE=$(cd "$(dirname "$0")" && pwd)
export GH=${GH:-$(cd "$HERE/../../.." && pwd)}
PKI=$GH/utopia-pixelpusher/pki

gc() { gcloud --project "$PROJECT" --quiet "$@"; }
retry() { for i in 1 2 3 4 5 6 7 8; do "$@" && return 0; echo "  retrying in 10s"; sleep 10; done; return 1; }

echo "== Image"
CTX=$(mktemp -d); trap 'rm -rf "$CTX"' EXIT
COMMITS=$("$HERE/context.sh" "$CTX")
echo "$COMMITS"
PP=$(echo "$COMMITS" | sed -n 's/^utopia-pixelpusher=//p')
IMAGE=${REGION}-docker.pkg.dev/${PROJECT}/${REPO}/pixelpusher:${PP}
if ! gc artifacts docker images describe "$IMAGE" >/dev/null 2>&1; then
  gc builds submit "$CTX" --region "$REGION" --config "$HERE/../cloudbuild.yaml" --substitutions "_IMAGE=$IMAGE"
fi
DIGEST=$(gc artifacts docker images describe "$IMAGE" --format 'value(image_summary.digest)')
echo "image $IMAGE@$DIGEST"

echo "== Secrets"
. "$HERE/../claim.sh"
claim_secrets pixelpusher
UTOPIA=$HERE/../../pki
# secret-name  file, if the secret is missing  env var the server reads
SECRETS="utopia-c2pa-root $UTOPIA/utopia-c2pa-root-g1.pem PKI_C2PA_ROOT_PEM
pixelpusher-claim-chain $UTOPIA/c2pa/pixelpusher.chain.pem PKI_CLAIM_SIGNER_CHAIN_PEM
pixelpusher-claim-key $UTOPIA/private/c2pa/pixelpusher.key PKI_CLAIM_SIGNER_KEY
pixelpusher-service-ed25519 $PKI/service-ed25519.key PKI_SERVICE_ED25519_KEY
pixelpusher-service-x25519 $PKI/service-x25519.key PKI_SERVICE_X25519_KEY"
gc iam service-accounts describe "$SA_EMAIL" >/dev/null 2>&1 ||
  gc iam service-accounts create "$SA" --display-name "PixelPusher (Cloud Run)"
SET_SECRETS="PKI_CAWG_ROOT_PEM=utopia-cawg-root:latest"
retry gc secrets add-iam-policy-binding utopia-cawg-root --member "serviceAccount:$SA_EMAIL" \
  --role roles/secretmanager.secretAccessor >/dev/null
while read -r name file var; do
  if ! gc secrets describe "$name" >/dev/null 2>&1; then
    [ -f "$file" ] || { echo "$file is missing: run utopia-pixelpusher/scripts/make-pki.sh" >&2; exit 1; }
    gc secrets create "$name" --replication-policy automatic --data-file "$file"
  fi
  retry gc secrets add-iam-policy-binding "$name" --member "serviceAccount:$SA_EMAIL" \
    --role roles/secretmanager.secretAccessor >/dev/null
  SET_SECRETS="$SET_SECRETS,$var=$name:latest"
done <<< "$SECRETS"

echo "== Cloud Run"
gc run deploy "$SERVICE" \
  --region "$REGION" \
  --image "${IMAGE%:*}@${DIGEST}" \
  --service-account "$SA_EMAIL" \
  --no-invoker-iam-check \
  --port 8080 \
  --cpu 1 --memory 1Gi \
  --min-instances 0 --max-instances 1 \
  --no-cpu-throttling \
  --session-affinity \
  --execution-environment gen2 \
  --set-env-vars "PUBLIC_ORIGIN=https://${DOMAIN},STUB_WALLET=0,TSA_URL=http://timestamp.digicert.com,CAWG_CRL_URL=https://ca.utopia-world.dev/crl https://ca.utopia-world.dev/root.crl,CAWG_CRL_PATH=/tmp/cawg-issuing.crl:/tmp/cawg-root.crl" \
  --set-secrets "$SET_SECRETS" \
  --labels "app=utopia-world,service=pixelpusher,commit=${PP}"

echo "== Domain mapping"
# DNS (Cloudflare, DNS only): pixelpusher CNAME ghs.googlehosted.com.
gc beta run domain-mappings describe --domain "$DOMAIN" --region "$REGION" >/dev/null 2>&1 ||
  gc beta run domain-mappings create --service "$SERVICE" --domain "$DOMAIN" --region "$REGION"

URL=$(gc run services describe "$SERVICE" --region "$REGION" --format 'value(status.url)')
echo "== Deployed: $URL (https://$DOMAIN)"
