#!/usr/bin/env bash
# Deploys the Utopia Film Registry (utopia-film-registry) to Cloud Run at https://film-registry.utopia-world.dev.
#
#   deploy/film-registry/deploy.sh [path to a utopia-film-registry checkout]
#
# The registry scales to zero and gets CPU only during requests: it keeps no state in memory.
#
# Safe to re-run. Builds the checkout's HEAD with Cloud Build (the CA's deploy script sets up the
# builder account and the image repository). Makes, if missing:
#   - a Firestore Enterprise database `films` with MongoDB compatibility, for BetterAuth's users and
#     sessions and the registry's films, film versions and people; the service signs in to it with
#     its own identity (OIDC). Not named film-registry, so it can't collide with a TRQP registry of
#     that name made by deploy/trqp/deploy.sh.
#   - the secret film-registry-issuer-key: a new Ed25519 key, kept locally in
#     pki/private/film-registry/issuer.key (ignored by git) for the Utopia CA certificate request
#   - the secret film-registry-better-auth-secret: random, signs BetterAuth sessions
#   - the secret utopia-id-client-film-registry: the registry's client secret at Utopia ID, its only way to sign in.
#     Shared with Utopia ID (CLIENT_SECRET_UTOPIA_FILM_REGISTRY), whichever deploy runs first makes it. Utopia ID's
#     config/clients.json must list utopia-film-registry, and Utopia ID must be redeployed with it
#     (deploy/phase4/deploy.sh id) before anyone can sign in.
#   - the service account utopia-film-registry-run, limited to that database and these secrets
#
# Optional secret:
#   film-registry-issuer-certs  the Utopia CA chain for the issuer key (PEM, leaf first). Without it the
#                               registry serves its DID document but refuses to save films, because a record
#                               without x5c would not pass the verifier. Getting the certificate needs the
#                               DID document live first, so the first deploy runs without it: see the steps
#                               printed at the end.
set -euo pipefail

PROJECT=utopia-world-identity
REGION=us-central1
SERVICE=utopia-film-registry
DOMAIN=film-registry.utopia-world.dev
DB=films
REPO=utopia
SA=utopia-film-registry-run
SA_EMAIL=${SA}@${PROJECT}.iam.gserviceaccount.com
KEY_SECRET=film-registry-issuer-key
CERTS_SECRET=film-registry-issuer-certs
AUTH_SECRET=film-registry-better-auth-secret
CLIENT_SECRET=utopia-id-client-film-registry
UTOPIA_ID_ISSUER=https://id.utopia-world.dev
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
SRC=${1:-$(cd "$ROOT/../utopia-film-registry" && pwd)}
LOCAL_KEY=$ROOT/pki/private/film-registry/issuer.key

gc() { gcloud --project "$PROJECT" --quiet "$@"; }
# A new service account takes a little while to show up in IAM.
retry() { for i in 1 2 3 4 5 6 7 8; do "$@" && return 0; echo "  retrying in 10s"; sleep 10; done; return 1; }

echo "== Image"
if [ -n "$(git -C "$SRC" status --porcelain)" ]; then
  echo "$SRC has uncommitted changes; commit them first" >&2
  exit 1
fi
COMMIT=$(git -C "$SRC" rev-parse --short=12 HEAD)
IMAGE=${REGION}-docker.pkg.dev/${PROJECT}/${REPO}/film-registry:${COMMIT}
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

echo "== Secrets"
if ! gc secrets describe "$KEY_SECRET" >/dev/null 2>&1; then
  if [ ! -f "$LOCAL_KEY" ]; then
    mkdir -p "$(dirname "$LOCAL_KEY")"
    # Node, not openssl: macOS's LibreSSL can't make Ed25519 keys.
    (umask 077 && node -e 'process.stdout.write(require("crypto").generateKeyPairSync("ed25519").privateKey.export({ type: "pkcs8", format: "pem" }))' > "$LOCAL_KEY")
    echo "made a new issuer key in $LOCAL_KEY"
  fi
  gc secrets create "$KEY_SECRET" --replication-policy automatic --data-file "$LOCAL_KEY"
fi
if ! gc secrets describe "$AUTH_SECRET" >/dev/null 2>&1; then
  openssl rand -base64 48 | tr -d '\n' | gc secrets create "$AUTH_SECRET" --replication-policy automatic --data-file -
fi
# The same form as deploy/phase4/deploy.sh's new_secret, so either deploy can make it first.
if ! gc secrets describe "$CLIENT_SECRET" >/dev/null 2>&1; then
  openssl rand -hex 32 | tr -d '\n' | gc secrets create "$CLIENT_SECRET" --replication-policy automatic --data-file=-
fi
SECRETS=("$KEY_SECRET" "$AUTH_SECRET" "$CLIENT_SECRET")
HAVE_CERTS=
if gc secrets describe "$CERTS_SECRET" >/dev/null 2>&1; then
  SECRETS+=("$CERTS_SECRET")
  HAVE_CERTS=1
fi

echo "== Service account"
gc iam service-accounts describe "$SA_EMAIL" >/dev/null 2>&1 ||
  gc iam service-accounts create "$SA" --display-name "Utopia Film Registry (Cloud Run)"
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

echo "== Cloud Run"
ENVFILE=$(mktemp); trap 'rm -f "$ENVFILE"' EXIT
cat > "$ENVFILE" <<ENV
PUBLIC_URL: "https://${DOMAIN}"
MONGODB_URI: "${MONGODB_URI}"
ISSUER_KEY: "/secrets/issuer-key/issuer.key"
UTOPIA_ID_ISSUER: "${UTOPIA_ID_ISSUER}"
UTOPIA_ID_CLIENT_ID: "utopia-film-registry"
ENV
SET_SECRETS="BETTER_AUTH_SECRET=${AUTH_SECRET}:latest,UTOPIA_ID_CLIENT_SECRET=${CLIENT_SECRET}:latest,/secrets/issuer-key/issuer.key=${KEY_SECRET}:latest"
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
  --cpu 1 --memory 512Mi \
  --min-instances 0 --max-instances 2 \
  --cpu-throttling \
  --execution-environment gen2 \
  --env-vars-file "$ENVFILE" \
  --set-secrets "$SET_SECRETS" \
  --labels "app=utopia-world,service=film-registry,commit=${COMMIT}"

echo "== Domain mapping"
# DNS (Cloudflare, DNS only): film-registry CNAME ghs.googlehosted.com.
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

The registry is up but can't sign records yet: its key has no certificate. To get one:
  1. Wait until https://${DOMAIN}/.well-known/did.json answers (DNS and the managed certificate).
  2. Get an invitation at https://ca.utopia-world.dev and enroll the key with did-web proofing, from ca-example-cawg:
       cargo run --bin enroll-wallet -- enroll --invitation '<url>' --agent did:web:${DOMAIN} --key ${LOCAL_KEY}
     (the key file must be the one in the ${KEY_SECRET} secret; if it isn't local, read it with
      gcloud secrets versions access latest --secret ${KEY_SECRET})
  3. Store the chain it writes (leaf, then the root) and redeploy:
       gcloud --project ${PROJECT} secrets create ${CERTS_SECRET} --replication-policy automatic --data-file <serial>.chain.pem
       $0
NEXT
fi
