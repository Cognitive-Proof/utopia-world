#!/usr/bin/env bash
# Deploys one of the Phase 4 services built on @cognitive-proof/didcomm-kit, or the delegation service, to Cloud Run.
#
#   deploy/phase4/deploy.sh citizens|id|hospital|store|delegate|films
#
#   citizens  utopia-citizenship   https://citizens.utopia-world.dev
#   id        utopia-id            https://id.utopia-world.dev
#   hospital  utopia-hospital      https://hospital.utopia-world.dev   (after id: they share a client secret)
#   (the film registry is deployed by deploy/film-registry/deploy.sh; it shares utopia-id-client-film-registry with id;
#    the No-AI Registry by deploy/no-ai/deploy.sh, which shares utopia-id-client-no-ai)
#   store     utopia-health-store  https://store.utopia-world.dev
#   delegate  utopia-delegate      https://delegate.utopia-world.dev   (after id: they share a client secret, and it asks for the scope card_key)
#   films     utopia-video-rental  https://films.utopia-world.dev      (its database is video-rental: `films` is the film registry's)
#
# Safe to re-run. Builds the committed HEAD of the service (git archive); the kit comes from GitHub Packages (for citizens,
# hospital and films, from npmjs.com, without a token), with the token in the secret github-packages-token (made by hand, see below). Makes, if missing: a Firestore Enterprise database
# with MongoDB compatibility, a service account limited to that database and this service's secrets, and those secrets,
# generated straight into Secret Manager. Scales to zero, one instance at most.
#
# Never replace once in use: utopia-id-subject-secret (every citizen would become a new user at every app), the
# *-wallet-key secrets (the DIDComm keys in the database become unreadable) and the *-issuer-key secrets (certify.sh does,
# once the new key is published beside the old one). Nor
# delegate-signing-key: every file an agent has signed would stop verifying, because validators read only the current key.
#
# After citizens and hospital answer at their own domain, deploy/phase4/certify.sh gets their Utopia CA certificate;
# run this again to publish it. The verifier refuses their credentials until then.
set -euo pipefail

NAME=${1:?usage: deploy.sh citizens|id|hospital|store|delegate|films}
PROJECT=utopia-world-identity
REGION=us-central1
REPO=utopia
HERE=$(cd "$(dirname "$0")" && pwd)
GH=$(cd "$HERE/../../.." && pwd)
DOMAIN=${NAME}.utopia-world.dev
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

gc() { gcloud --project "$PROJECT" --quiet "$@"; }
# A new service account takes a little while to show up in IAM, and parallel IAM changes can collide.
retry() { for i in 1 2 3 4 5 6 7 8; do "$@" && return 0; echo "  retrying in 10s"; sleep 10; done; return 1; }

ENVFILE=$TMP/env.yaml
BUILD=cloudbuild-packages.yaml
CPU=--cpu-throttling
. "$HERE/../published_keys.sh"
SECRETS=()   # ENV_NAME=secret, or /path=secret for a file
new_secret() { # name: 32 random bytes, unless it exists
  gc secrets describe "$1" >/dev/null 2>&1 ||
    openssl rand -hex 32 | tr -d '\n' | gc secrets create "$1" --replication-policy automatic --data-file=-
}
new_issuer_key() { # name: a P-256 key, PKCS#8 PEM, unless it exists
  gc secrets describe "$1" >/dev/null 2>&1 ||
    node -e 'process.stdout.write(require("crypto").generateKeyPairSync("ec",{namedCurve:"P-256"}).privateKey.export({type:"pkcs8",format:"pem"}))' |
      gc secrets create "$1" --replication-policy automatic --data-file=-
}
new_ed25519_key() { # name: PKCS#8 PEM, unless it exists. Node, not openssl: macOS's LibreSSL can't make these
  gc secrets describe "$1" >/dev/null 2>&1 ||
    node -e 'process.stdout.write(require("crypto").generateKeyPairSync("ed25519").privateKey.export({type:"pkcs8",format:"pem"}))' |
      gc secrets create "$1" --replication-policy automatic --data-file=-
}
secret() { new_secret "$2"; SECRETS+=("$1=$2"); }
issuer() { # prefix: the signing key, and its certificate chain once there is one
  new_issuer_key "$1-issuer-key"
  SECRETS+=("/secrets/issuer-key/issuer.key=$1-issuer-key")
  echo 'ISSUER_KEY: "/secrets/issuer-key/issuer.key"' >> "$ENVFILE"
  published_keys "$1" "$1-issuer-key" >> "$ENVFILE"
  if gc secrets describe "$1-issuer-certs" >/dev/null 2>&1; then
    SECRETS+=("/secrets/issuer-certs/chain.pem=$1-issuer-certs")
    echo 'ISSUER_CERTS: "/secrets/issuer-certs/chain.pem"' >> "$ENVFILE"
  fi
}

echo "PUBLIC_URL: \"https://${DOMAIN}\"" > "$ENVFILE"
VERIFIER='VERIFIER_URL: "https://verify.utopia-world.dev"'
case "$NAME" in
  citizens)
    SRC=utopia-citizenship DB=citizens
    BUILD=cloudbuild.yaml
    secret BETTER_AUTH_SECRET citizens-better-auth-secret
    secret WALLET_KEY citizens-wallet-key
    secret ADMIN_TOKEN citizens-admin-token
    issuer citizens ;;
  id)
    SRC=utopia-id DB=utopia-id
    secret COOKIE_KEYS utopia-id-cookie-keys
    secret SUBJECT_SECRET utopia-id-subject-secret
    secret WALLET_KEY utopia-id-wallet-key
    secret CLIENT_SECRET_UTOPIA_HOSPITAL utopia-id-client-hospital
    secret CLIENT_SECRET_UTOPIA_FILM_REGISTRY utopia-id-client-film-registry
    secret CLIENT_SECRET_UTOPIA_DELEGATE utopia-id-client-delegate
    secret CLIENT_SECRET_UTOPIA_NO_AI utopia-id-client-no-ai
    gc secrets describe utopia-id-signing-keys >/dev/null 2>&1 || {
      (umask 077; cd "$GH/$SRC" && node --import tsx scripts/keys.ts new "$TMP/keys.json" >/dev/null)
      gc secrets create utopia-id-signing-keys --replication-policy automatic --data-file="$TMP/keys.json"
      rm -f "$TMP/keys.json"
    }
    SECRETS+=("/secrets/signing-keys/keys.json=utopia-id-signing-keys")
    { echo "$VERIFIER"; echo 'SIGNING_KEYS_FILE: "/secrets/signing-keys/keys.json"'; } >> "$ENVFILE" ;;
  hospital)
    SRC=utopia-hospital DB=hospital
    BUILD=cloudbuild.yaml
    secret BETTER_AUTH_SECRET hospital-better-auth-secret
    secret WALLET_KEY hospital-wallet-key
    secret ADMIN_TOKEN hospital-admin-token
    secret UTOPIA_ID_CLIENT_SECRET utopia-id-client-hospital
    issuer hospital
    { echo "$VERIFIER"; echo 'UTOPIA_ID_ISSUER: "https://id.utopia-world.dev"'; } >> "$ENVFILE" ;;
  store)
    SRC=utopia-health-store DB=store
    secret WALLET_KEY store-wallet-key
    echo "$VERIFIER" >> "$ENVFILE" ;;
  delegate)
    SRC=utopia-delegate DB=delegate
    secret UTOPIA_ID_CLIENT_SECRET utopia-id-client-delegate
    new_ed25519_key delegate-signing-key
    SECRETS+=("/secrets/signing-key/service.pem=delegate-signing-key")
    # Signs only the list of what was revoked, as did:web:delegate.utopia-world.dev:status
    new_ed25519_key delegate-status-key
    SECRETS+=("/secrets/status-key/status.pem=delegate-status-key")
    # DigiCert's stamps aren't on C2PA's list of authorities, but no validator checks that for identities yet
    { echo "$VERIFIER"
      echo 'SIGNING_KEY_FILE: "/secrets/signing-key/service.pem"'
      echo 'STATUS_KEY_FILE: "/secrets/status-key/status.pem"'
      echo 'UTOPIA_ID_URL: "https://id.utopia-world.dev"'
      echo 'UTOPIA_ID_CLIENT_ID: "utopia-delegate"'
      echo 'TIME_STAMP_URL: "http://timestamp.digicert.com"'; } >> "$ENVFILE" ;;
  films)
    SRC=utopia-video-rental DB=video-rental
    BUILD=cloudbuild.yaml
    # It goes on with an agent's reservation after it has answered the wallet
    CPU=--no-cpu-throttling
    secret WALLET_KEY films-wallet-key
    issuer films
    echo "$VERIFIER" >> "$ENVFILE" ;;
  *) echo "unknown service $NAME" >&2; exit 1 ;;
esac
SERVICE=utopia-${NAME}
SA=utopia-${NAME}-runtime
SA_EMAIL=${SA}@${PROJECT}.iam.gserviceaccount.com

echo "== Image"
if [ -n "$(git -C "$GH/$SRC" status --porcelain --untracked-files=no)" ]; then
  echo "$GH/$SRC has uncommitted changes; commit them first" >&2; exit 1
fi
COMMIT=$(git -C "$GH/$SRC" rev-parse --short=12 HEAD)
IMAGE=${REGION}-docker.pkg.dev/${PROJECT}/${REPO}/${SRC}:${COMMIT}
if ! gc artifacts docker images describe "$IMAGE" >/dev/null 2>&1; then
  if [ "$BUILD" = cloudbuild-packages.yaml ]; then
    # A GitHub token (classic) with read:packages and nothing else, put there by hand once:
    #   gcloud --project utopia-world-identity secrets create github-packages-token --replication-policy automatic --data-file=-
    # The one stored on 2026-12-22 EXPIRES ON 2027-03-22; builds fail from then on (what is running isn't affected).
    # Replace it with `secrets versions add github-packages-token --data-file=-`.
    gc secrets describe github-packages-token >/dev/null 2>&1 ||
      { echo "no secret github-packages-token: see the comment in $0" >&2; exit 1; }
    retry gc secrets add-iam-policy-binding github-packages-token \
      --member "serviceAccount:utopia-builder@${PROJECT}.iam.gserviceaccount.com" \
      --role roles/secretmanager.secretAccessor >/dev/null
  fi
  mkdir -p "$TMP/ctx"
  git -C "$GH/$SRC" archive HEAD | tar -x -C "$TMP/ctx"
  gc builds submit "$TMP/ctx" --region "$REGION" --config "$HERE/../$BUILD" --substitutions "_IMAGE=$IMAGE"
fi
DIGEST=$(gc artifacts docker images describe "$IMAGE" --format 'value(image_summary.digest)')
echo "image $IMAGE@$DIGEST"

echo "== Firestore database $DB"
if ! gc firestore databases describe --database "$DB" >/dev/null 2>&1; then
  gc firestore databases create --database "$DB" --edition enterprise --location "$REGION" \
    --enable-mongodb-compatible-data-access
  # Right after creation Firestore can refuse an update as a concurrent change; try again.
  retry gc firestore databases update --database "$DB" --delete-protection
fi
UID_=$(gc firestore databases describe --database "$DB" --format 'value(uid)')
echo "MONGODB_URI: \"mongodb://${UID_}.${REGION}.firestore.goog:443/${DB}?loadBalanced=true&tls=true&retryWrites=false&authMechanism=MONGODB-OIDC&authMechanismProperties=ENVIRONMENT:gcp,TOKEN_RESOURCE:FIRESTORE\"" >> "$ENVFILE"

echo "== Service account"
gc iam service-accounts describe "$SA_EMAIL" >/dev/null 2>&1 ||
  gc iam service-accounts create "$SA" --display-name "$SERVICE (Cloud Run)"
SET_SECRETS=
for s in "${SECRETS[@]}"; do
  retry gc secrets add-iam-policy-binding "${s#*=}" --member "serviceAccount:$SA_EMAIL" \
    --role roles/secretmanager.secretAccessor >/dev/null
  SET_SECRETS+="${SET_SECRETS:+,}${s}:latest"
done
# Read and write that database, and create its indexes.
for role in roles/datastore.user roles/datastore.indexAdmin; do
  retry gc projects add-iam-policy-binding "$PROJECT" --member "serviceAccount:$SA_EMAIL" --role "$role" \
    --condition "title=${DB}-db,expression=resource.name == \"projects/${PROJECT}/databases/${DB}\"" >/dev/null
done

echo "== Cloud Run"
# All state is in the database and /didcomm holds each answer until its work is done, so CPU during requests is enough.
# Not for films: see above. It also has agents' reservations in memory, which go when it scales to zero.
# A new service account's database access takes a minute or two to work, and the service needs it to start.
retry gc run deploy "$SERVICE" \
  --region "$REGION" \
  --image "${IMAGE%:*}@${DIGEST}" \
  --service-account "$SA_EMAIL" \
  --no-invoker-iam-check \
  --port 8080 \
  --cpu 1 --memory 1Gi \
  --min-instances 0 --max-instances 1 \
  "$CPU" --cpu-boost \
  --execution-environment gen2 \
  --env-vars-file "$ENVFILE" \
  --set-secrets "$SET_SECRETS" \
  --labels "app=utopia-world,service=${NAME},commit=${COMMIT}"

echo "== Domain mapping"
# DNS (Cloudflare, DNS only): <name> CNAME ghs.googlehosted.com.
gc beta run domain-mappings describe --domain "$DOMAIN" --region "$REGION" >/dev/null 2>&1 ||
  gc beta run domain-mappings create --service "$SERVICE" --domain "$DOMAIN" --region "$REGION"

URL=$(gc run services describe "$SERVICE" --region "$REGION" --format 'value(status.url)')
echo "== Deployed: $URL (https://$DOMAIN)"
