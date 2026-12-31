#!/usr/bin/env bash
# Deploys the Utopia No-AI Registry (utopia-no-ai) to Cloud Run at https://no-ai.utopia-world.dev.
#
#   deploy/no-ai/deploy.sh [path to a utopia-no-ai checkout]
#
# It scales to zero and gets CPU only during requests. It runs as ONE instance: an image being declared, and the
# WebSocket of the wallet signing for it, are in that instance's memory. While someone declares an image, their page asks
# for news all the time, which keeps the instance and its CPU. A deploy or restart ends declarations in progress.
#
# Before the first run:
#   - its C2PA certificate: in trust-list/, python tools/c2pa_ca.py issue no-ai "Utopia No-AI Registry" --ed25519
#   - in utopia-id, config/clients.json must list utopia-no-ai; then deploy/phase4/deploy.sh id
#
# Safe to re-run. Builds the checkout's HEAD with Cloud Build (deploy/phase4/deploy.sh explains the secret
# github-packages-token). Makes, if missing:
#   - a Firestore Enterprise database `no-ai` with MongoDB compatibility: users, sessions and declarations, with a small
#     copy of each image for staff
#   - the secret no-ai-issuer-key: a new Ed25519 key, kept locally in pki/private/no-ai/issuer.key (ignored by git).
#     Never replace it by hand once in use: every credential in an image would stop verifying. ../certify.sh does it,
#     once the new key is published beside the old one
#   - the secrets no-ai-better-auth-secret and no-ai-admin-token (which opens /admin), random
#   - the secret utopia-id-client-no-ai, shared with Utopia ID (CLIENT_SECRET_UTOPIA_NO_AI): whichever deploys first makes it
#   - the secrets no-ai-claim-key and no-ai-claim-chain, its C2PA claim signer (../claim.sh)
#   - the bucket utopia-world-identity-signed-images: signed images wait there to be downloaded, and go after 7 days
#   - the service account utopia-no-ai-run, limited to that database, that bucket and these secrets
#
# Optional secret:
#   no-ai-issuer-certs  the Utopia CA chain for the issuer key (PEM, leaf first). Without it the registry serves its DID
#                       document but backs no images. The first deploy runs without it: see the steps printed at the end.
set -euo pipefail

PROJECT=utopia-world-identity
REGION=us-central1
SERVICE=utopia-no-ai
DOMAIN=no-ai.utopia-world.dev
DB=no-ai
REPO=utopia
SA=utopia-no-ai-run
SA_EMAIL=${SA}@${PROJECT}.iam.gserviceaccount.com
KEY_SECRET=no-ai-issuer-key
CERTS_SECRET=no-ai-issuer-certs
CLAIM_KEY_SECRET=no-ai-claim-key
CLAIM_CHAIN_SECRET=no-ai-claim-chain
BUCKET=${PROJECT}-signed-images
AUTH_SECRET=no-ai-better-auth-secret
ADMIN_SECRET=no-ai-admin-token
CLIENT_SECRET=utopia-id-client-no-ai
UTOPIA_ID_ISSUER=https://id.utopia-world.dev
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
SRC=${1:-$(cd "$ROOT/../utopia-no-ai" && pwd)}
LOCAL_KEY=$ROOT/pki/private/no-ai/issuer.key

gc() { gcloud --project "$PROJECT" --quiet "$@"; }
# A new service account takes a little while to show up in IAM.
retry() { for i in 1 2 3 4 5 6 7 8; do "$@" && return 0; echo "  retrying in 10s"; sleep 10; done; return 1; }

echo "== Image"
if [ -n "$(git -C "$SRC" status --porcelain)" ]; then
  echo "$SRC has uncommitted changes; commit them first" >&2
  exit 1
fi
COMMIT=$(git -C "$SRC" rev-parse --short=12 HEAD)
IMAGE=${REGION}-docker.pkg.dev/${PROJECT}/${REPO}/no-ai:${COMMIT}
if ! gc artifacts docker images describe "$IMAGE" >/dev/null 2>&1; then
  gc secrets describe github-packages-token >/dev/null 2>&1 ||
    { echo "no secret github-packages-token: see the comment in deploy/phase4/deploy.sh" >&2; exit 1; }
  retry gc secrets add-iam-policy-binding github-packages-token \
    --member "serviceAccount:utopia-builder@${PROJECT}.iam.gserviceaccount.com" \
    --role roles/secretmanager.secretAccessor >/dev/null
  # The committed files only: a checkout has gigabytes of Rust build output
  CTX=$(mktemp -d)
  git -C "$SRC" archive HEAD | tar -x -C "$CTX"
  gc builds submit "$CTX" --region "$REGION" --config "$HERE/../cloudbuild-packages.yaml" --substitutions "_IMAGE=$IMAGE"
  rm -rf "$CTX"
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

echo "== Secrets"
# An Ed25519 key in a secret, with a local copy: ed25519_secret <secret> <local file>
ed25519_secret() {
  gc secrets describe "$1" >/dev/null 2>&1 && return
  if [ ! -f "$2" ]; then
    mkdir -p "$(dirname "$2")"
    # Node, not openssl: macOS's LibreSSL can't make Ed25519 keys.
    (umask 077 && node -e 'process.stdout.write(require("crypto").generateKeyPairSync("ed25519").privateKey.export({ type: "pkcs8", format: "pem" }))' > "$2")
    echo "made a new key in $2"
  fi
  gc secrets create "$1" --replication-policy automatic --data-file "$2"
}
ed25519_secret "$KEY_SECRET" "$LOCAL_KEY"
. "$HERE/../claim.sh"
. "$HERE/../published_keys.sh"
claim_secrets no-ai
if ! gc secrets describe "$AUTH_SECRET" >/dev/null 2>&1; then
  openssl rand -base64 48 | tr -d '\n' | gc secrets create "$AUTH_SECRET" --replication-policy automatic --data-file -
fi
if ! gc secrets describe "$ADMIN_SECRET" >/dev/null 2>&1; then
  openssl rand -hex 32 | tr -d '\n' | gc secrets create "$ADMIN_SECRET" --replication-policy automatic --data-file=-
fi
# The same form as deploy/phase4/deploy.sh's new_secret, so either deploy can make it first.
if ! gc secrets describe "$CLIENT_SECRET" >/dev/null 2>&1; then
  openssl rand -hex 32 | tr -d '\n' | gc secrets create "$CLIENT_SECRET" --replication-policy automatic --data-file=-
fi
SECRETS=("$KEY_SECRET" "$AUTH_SECRET" "$ADMIN_SECRET" "$CLIENT_SECRET" "$CLAIM_KEY_SECRET" "$CLAIM_CHAIN_SECRET")
HAVE_CERTS=
if gc secrets describe "$CERTS_SECRET" >/dev/null 2>&1; then
  SECRETS+=("$CERTS_SECRET")
  HAVE_CERTS=1
fi

echo "== Service account"
gc iam service-accounts describe "$SA_EMAIL" >/dev/null 2>&1 ||
  gc iam service-accounts create "$SA" --display-name "Utopia No-AI Registry (Cloud Run)"
for s in "${SECRETS[@]}"; do
  retry gc secrets add-iam-policy-binding "$s" --member "serviceAccount:$SA_EMAIL" \
    --role roles/secretmanager.secretAccessor >/dev/null
done
# Read and write that database, and create its indexes (BetterAuth and the registry make theirs at start-up).
for role in roles/datastore.user roles/datastore.indexAdmin; do
  retry gc projects add-iam-policy-binding "$PROJECT" --member "serviceAccount:$SA_EMAIL" \
    --role "$role" \
    --condition "title=${DB}-db,expression=resource.name == \"projects/${PROJECT}/databases/${DB}\"" >/dev/null
done

echo "== Bucket $BUCKET"
if ! gc storage buckets describe "gs://$BUCKET" >/dev/null 2>&1; then
  # No soft delete: a deleted image is gone
  gc storage buckets create "gs://$BUCKET" --location "$REGION" --uniform-bucket-level-access \
    --public-access-prevention --soft-delete-duration 0
fi
LIFECYCLE=$(mktemp)
echo '{"rule":[{"action":{"type":"Delete"},"condition":{"age":7}}]}' > "$LIFECYCLE"
gc storage buckets update "gs://$BUCKET" --lifecycle-file "$LIFECYCLE" >/dev/null
rm -f "$LIFECYCLE"
for role in roles/storage.objectCreator roles/storage.objectViewer; do
  retry gc storage buckets add-iam-policy-binding "gs://$BUCKET" --member "serviceAccount:$SA_EMAIL" --role "$role" >/dev/null
done

echo "== Cloud Run"
ENVFILE=$(mktemp); trap 'rm -f "$ENVFILE"' EXIT
cat > "$ENVFILE" <<ENV
PUBLIC_URL: "https://${DOMAIN}"
MONGODB_URI: "${MONGODB_URI}"
ISSUER_KEY: "/secrets/issuer-key/issuer.key"
UTOPIA_ID_ISSUER: "${UTOPIA_ID_ISSUER}"
UTOPIA_ID_CLIENT_ID: "utopia-no-ai"
SIGNED_IMAGES_BUCKET: "${BUCKET}"
CLAIM_KEY: "/secrets/claim-key/claim.key"
CLAIM_CERTS: "/secrets/claim-certs/chain.pem"
ENV
published_keys no-ai "$KEY_SECRET" >> "$ENVFILE"
SET_SECRETS="BETTER_AUTH_SECRET=${AUTH_SECRET}:latest,ADMIN_TOKEN=${ADMIN_SECRET}:latest,UTOPIA_ID_CLIENT_SECRET=${CLIENT_SECRET}:latest,/secrets/issuer-key/issuer.key=${KEY_SECRET}:latest,/secrets/claim-key/claim.key=${CLAIM_KEY_SECRET}:latest,/secrets/claim-certs/chain.pem=${CLAIM_CHAIN_SECRET}:latest"
if [ -n "$HAVE_CERTS" ]; then
  echo 'ISSUER_CERTS: "/secrets/issuer-certs/chain.pem"' >> "$ENVFILE"
  SET_SECRETS+=",/secrets/issuer-certs/chain.pem=${CERTS_SECRET}:latest"
fi
gc run deploy "$SERVICE" \
  --region "$REGION" \
  --image "${IMAGE%:*}@${DIGEST}" \
  --service-account "$SA_EMAIL" \
  --no-invoker-iam-check \
  --port 8080 \
  --cpu 1 --memory 2Gi \
  --min-instances 0 --max-instances 1 \
  --timeout 900 \
  --cpu-throttling \
  --execution-environment gen2 \
  --env-vars-file "$ENVFILE" \
  --set-secrets "$SET_SECRETS" \
  --labels "app=utopia-world,service=no-ai,commit=${COMMIT}"

echo "== Domain mapping"
# DNS (Cloudflare, DNS only): no-ai CNAME ghs.googlehosted.com.
gc beta run domain-mappings describe --domain "$DOMAIN" --region "$REGION" >/dev/null 2>&1 ||
  gc beta run domain-mappings create --service "$SERVICE" --domain "$DOMAIN" --region "$REGION"

URL=$(gc run services describe "$SERVICE" --region "$REGION" --format 'value(status.url)')

echo "== Smoke test ($URL)"
curl -fsS "$URL/health" >/dev/null && echo "health: ok"
if curl -fsS "${UTOPIA_ID_ISSUER}/.well-known/openid-configuration" >/dev/null 2>&1; then
  echo "Utopia ID: answering at ${UTOPIA_ID_ISSUER}"
else
  echo "Utopia ID: not answering at ${UTOPIA_ID_ISSUER}; nobody can sign in until it does" >&2
fi
curl -fsS "$URL/.well-known/did.json" | python3 -c '
import json, sys
doc = json.load(sys.stdin)
jwk = doc["verificationMethod"][0]["publicKeyJwk"]
print("DID document:", doc["id"], "with x5c" if "x5c" in jwk else "without x5c (not certified yet)")'

echo "== Deployed: $URL (https://$DOMAIN)"
if [ -z "$HAVE_CERTS" ]; then
  cat <<NEXT

The registry is up but can't back images yet: its key has no certificate. To get one:
  1. Wait until https://${DOMAIN}/.well-known/did.json answers (DNS and the managed certificate).
  2. Run deploy/certify.sh no-ai, then this again.
NEXT
fi
