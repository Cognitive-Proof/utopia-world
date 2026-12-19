#!/usr/bin/env bash
# Deploys AUTRA, the performers' guild (AUTRA-guild), to Cloud Run at https://autra.utopia-world.dev.
#
#   deploy/autra/deploy.sh [path to an AUTRA-guild checkout]
#   ALWAYS_ON=1 deploy/autra/deploy.sh   # one always-on instance (about $45-65 a month)
#
# By default AUTRA is off: it scales to zero and gets CPU only during requests, so it costs nothing
# idle. A request wakes it, but a DIDComm card exchange may not finish (see Cloud Run below).
#
# Safe to re-run. Builds the checkout's HEAD with Cloud Build (the CA's deploy script sets up the
# builder account and the image repository). Makes, if missing:
#   - a Firestore Enterprise database `autra` with MongoDB compatibility, for BetterAuth's users and
#     sessions and the membership cards; the service signs in to it with its own identity (OIDC)
#   - the service account utopia-autra-runtime, limited to that database and AUTRA's secrets
#
# Secrets it expects in Secret Manager:
#   autra-issuer-key          AUTRA's Ed25519 issuer key, PKCS#8 PEM (its did:web key; local copy in
#                             pki/private/autra/issuer.key, for the Utopia CA certificate request)
#   autra-wallet-key          encrypts Credo's Askar store
#   autra-better-auth-secret  signs BetterAuth sessions
#   autra-issuer-certs        optional: the Utopia CA chain for the issuer key (PEM, leaf first),
#                             published as x5c in the DID document once it exists
set -euo pipefail

PROJECT=utopia-world-identity
REGION=us-central1
SERVICE=utopia-autra
DOMAIN=autra.utopia-world.dev
DB=autra
REPO=utopia
SA=utopia-autra-runtime
SA_EMAIL=${SA}@${PROJECT}.iam.gserviceaccount.com
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=${1:-$(cd "$HERE/../../../AUTRA-guild" && pwd)}

gc() { gcloud --project "$PROJECT" --quiet "$@"; }
# A new service account takes a little while to show up in IAM.
retry() { for i in 1 2 3 4 5 6 7 8; do "$@" && return 0; echo "  retrying in 10s"; sleep 10; done; return 1; }

echo "== Image"
if [ -n "$(git -C "$SRC" status --porcelain)" ]; then
  echo "$SRC has uncommitted changes; commit them first" >&2
  exit 1
fi
COMMIT=$(git -C "$SRC" rev-parse --short=12 HEAD)
IMAGE=${REGION}-docker.pkg.dev/${PROJECT}/${REPO}/autra-guild:${COMMIT}
if ! gc artifacts docker images describe "$IMAGE" >/dev/null 2>&1; then
  gc builds submit "$SRC" --region "$REGION" --config "$HERE/../cloudbuild.yaml" --substitutions "_IMAGE=$IMAGE"
fi
DIGEST=$(gc artifacts docker images describe "$IMAGE" --format 'value(image_summary.digest)')
echo "image $IMAGE@$DIGEST"

echo "== Firestore database $DB"
gc services enable firestore.googleapis.com
if ! gc firestore databases describe --database "$DB" >/dev/null 2>&1; then
  gc firestore databases create --database "$DB" --edition enterprise --location "$REGION" \
    --enable-mongodb-compatible-data-access
  # Right after creation Firestore can refuse an update as a concurrent change; try again.
  retry gc firestore databases update --database "$DB" --delete-protection
fi
UID_=$(gc firestore databases describe --database "$DB" --format 'value(uid)')
MONGODB_URI="mongodb://${UID_}.${REGION}.firestore.goog:443/${DB}?loadBalanced=true&tls=true&retryWrites=false&authMechanism=MONGODB-OIDC&authMechanismProperties=ENVIRONMENT:gcp,TOKEN_RESOURCE:FIRESTORE"

echo "== Service account"
gc iam service-accounts describe "$SA_EMAIL" >/dev/null 2>&1 ||
  gc iam service-accounts create "$SA" --display-name "AUTRA (Cloud Run)"
SECRETS=(autra-issuer-key autra-wallet-key autra-better-auth-secret)
gc secrets describe autra-issuer-certs >/dev/null 2>&1 && SECRETS+=(autra-issuer-certs)
for s in "${SECRETS[@]}"; do
  retry gc secrets add-iam-policy-binding "$s" --member "serviceAccount:$SA_EMAIL" \
    --role roles/secretmanager.secretAccessor >/dev/null
done
# Read and write that database, and create its indexes (BetterAuth and the app make theirs at start-up).
for role in roles/datastore.user roles/datastore.indexAdmin; do
  retry gc projects add-iam-policy-binding "$PROJECT" --member "serviceAccount:$SA_EMAIL" \
    --role "$role" \
    --condition "title=${DB}-db,expression=resource.name == \"projects/${PROJECT}/databases/${DB}\"" >/dev/null
done

echo "== Cloud Run"
# Issuing needs ALWAYS_ON=1: one instance, always on. A DIDComm exchange lives in this instance's
# Askar store (/tmp) from the invitation until the wallet has the card, and Credo sends the offer and
# the credential from event handlers after the wallet's request has been answered, so the CPU must
# not be throttled.
if [ "${ALWAYS_ON:-0}" = 1 ]; then
  SCALING=(--min-instances 1 --max-instances 1 --no-cpu-throttling)
else
  SCALING=(--min-instances 0 --max-instances 1 --cpu-throttling)
fi
echo "always on: ${ALWAYS_ON:-0}"
ENVFILE=$(mktemp); trap 'rm -f "$ENVFILE"' EXIT
cat > "$ENVFILE" <<ENV
PUBLIC_URL: "https://${DOMAIN}"
MONGODB_URI: "${MONGODB_URI}"
DATA_DIR: "/tmp/data"
ISSUER_KEY: "/secrets/issuer-key/issuer.key"
CREDO_LOG: "Warn"
ENV
SET_SECRETS="WALLET_KEY=autra-wallet-key:latest,BETTER_AUTH_SECRET=autra-better-auth-secret:latest,/secrets/issuer-key/issuer.key=autra-issuer-key:latest"
if [[ " ${SECRETS[*]} " == *" autra-issuer-certs "* ]]; then
  echo 'ISSUER_CERTS: "/secrets/issuer-certs/chain.pem"' >> "$ENVFILE"
  SET_SECRETS+=",/secrets/issuer-certs/chain.pem=autra-issuer-certs:latest"
fi
gc run deploy "$SERVICE" \
  --region "$REGION" \
  --image "${IMAGE%:*}@${DIGEST}" \
  --service-account "$SA_EMAIL" \
  --no-invoker-iam-check \
  --port 8080 \
  --cpu 1 --memory 1Gi \
  "${SCALING[@]}" \
  --session-affinity \
  --execution-environment gen2 \
  --env-vars-file "$ENVFILE" \
  --set-secrets "$SET_SECRETS" \
  --labels "app=utopia-world,service=autra,commit=${COMMIT}"

echo "== Domain mapping"
# DNS (Cloudflare, DNS only): autra CNAME ghs.googlehosted.com.
gc beta run domain-mappings describe --domain "$DOMAIN" --region "$REGION" >/dev/null 2>&1 ||
  gc beta run domain-mappings create --service "$SERVICE" --domain "$DOMAIN" --region "$REGION"

URL=$(gc run services describe "$SERVICE" --region "$REGION" --format 'value(status.url)')
echo "== Deployed: $URL (https://$DOMAIN)"
