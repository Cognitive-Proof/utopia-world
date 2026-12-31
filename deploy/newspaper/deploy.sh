#!/usr/bin/env bash
# Deploys the Utopia Newspaper (Cognitive-Proof/utopia-newspaper) to Cloud Run at
# https://newspaper.utopia-world.dev.
#
#   deploy/newspaper/deploy.sh
#
# GH=<folder> names the folder with the sibling checkouts, if this one isn't beside them (a worktree).
#
# It keeps a copy of both of the CA's revocation lists, its issuing CA's (/crl) and the root's (/root.crl), read anew
# at each sign-off. A CA without an issuing CA has no /root.crl: its /crl is the root's, and that is enough.
#
# Contributors submit a text (and photo); their wallet shows its certificate and then consents; the newspaper publishes it with a C2PA manifest and stores it in the lookup service
# (lookup.utopia-world.dev), which it writes to as utopia-newspaper-runtime: that account must be in
# deploy/lookup/writers.
#
# Builds from the sibling checkouts' committed HEADs (context.sh). Safe to re-run. Makes, if missing:
#   - a Firestore Enterprise database `newspaper` with MongoDB compatibility (post metadata); the service
#     signs in with its own identity (OIDC)
#   - a private bucket for post files (the signed article, manifests, photo and the private submission
#     ZIP), mounted at /data/posts
#   - the secrets newspaper-claim-key and newspaper-claim-chain, its C2PA claim signer (../claim.sh)
#   - the secret newspaper-agent-key, from utopia-newspaper/pki (made by its scripts/make-pki.sh): the publisher's key,
#     which signs its cawg.publisher identity and the consent credentials, and is in its DID document
#   - the service account utopia-newspaper-runtime, limited to those
#
# It uses utopia-cawg-root (made by deploy/type-o) as the CAWG root for itself and for contributors' wallets, so a
# contributor needs a certificate from the Utopia CA.
#
# The secret newspaper-publisher-certs is optional: the Utopia CA chain for the publisher's key. The CA reads the key
# from the live DID document, so: deploy, run ../certify.sh newspaper, deploy again. Until then nothing can be published.
#
# Consent sessions live in memory and run while the page waits: one instance, session affinity, CPU
# always allocated while it runs. It still scales to zero.
set -euo pipefail

PROJECT=utopia-world-identity
REGION=us-central1
SERVICE=utopia-newspaper
DOMAIN=newspaper.utopia-world.dev
LOOKUP=https://lookup.utopia-world.dev
DB=newspaper
BUCKET=${PROJECT}-newspaper-posts
REPO=utopia
SA=utopia-newspaper-runtime
SA_EMAIL=${SA}@${PROJECT}.iam.gserviceaccount.com
HERE=$(cd "$(dirname "$0")" && pwd)
export GH=${GH:-$(cd "$HERE/../../.." && pwd)}
PKI=$GH/utopia-newspaper/pki

gc() { gcloud --project "$PROJECT" --quiet "$@"; }
retry() { for i in 1 2 3 4 5 6 7 8; do "$@" && return 0; echo "  retrying in 10s"; sleep 10; done; return 1; }

echo "== Image"
CTX=$(mktemp -d); ENVFILE=$(mktemp); trap 'rm -rf "$CTX" "$ENVFILE"' EXIT
COMMITS=$("$HERE/context.sh" "$CTX")
echo "$COMMITS"
NEWS=$(echo "$COMMITS" | sed -n 's/^utopia-newspaper=//p')
IMAGE=${REGION}-docker.pkg.dev/${PROJECT}/${REPO}/newspaper:${NEWS}
if ! gc artifacts docker images describe "$IMAGE" >/dev/null 2>&1; then
  gc builds submit "$CTX" --region "$REGION" --config "$HERE/../cloudbuild.yaml" --substitutions "_IMAGE=$IMAGE"
fi
DIGEST=$(gc artifacts docker images describe "$IMAGE" --format 'value(image_summary.digest)')
echo "image $IMAGE@$DIGEST"

echo "== Firestore database $DB"
if ! gc firestore databases describe --database "$DB" >/dev/null 2>&1; then
  gc firestore databases create --database "$DB" --edition enterprise --location "$REGION" \
    --enable-mongodb-compatible-data-access
  retry gc firestore databases update --database "$DB" --delete-protection
fi
UID_=$(gc firestore databases describe --database "$DB" --format 'value(uid)')
MONGO_URI="mongodb://${UID_}.${REGION}.firestore.goog:443/${DB}?loadBalanced=true&tls=true&retryWrites=false&authMechanism=MONGODB-OIDC&authMechanismProperties=ENVIRONMENT:gcp,TOKEN_RESOURCE:FIRESTORE"

echo "== Bucket gs://$BUCKET"
gc storage buckets describe "gs://$BUCKET" >/dev/null 2>&1 ||
  gc storage buckets create "gs://$BUCKET" --location "$REGION" --uniform-bucket-level-access \
    --public-access-prevention

echo "== Secrets"
secret() { # name file
  gc secrets describe "$1" >/dev/null 2>&1 && return
  [ -f "$2" ] || { echo "$2 is missing: run utopia-newspaper/scripts/make-pki.sh" >&2; exit 1; }
  gc secrets create "$1" --replication-policy automatic --data-file "$2"
}
. "$HERE/../claim.sh"
. "$HERE/../published_keys.sh"
claim_secrets newspaper
secret newspaper-agent-key "$PKI/agent.key"
SECRETS=(newspaper-claim-chain newspaper-claim-key newspaper-agent-key utopia-cawg-root)
HAVE_CERTS=
if gc secrets describe newspaper-publisher-certs >/dev/null 2>&1; then
  SECRETS+=(newspaper-publisher-certs)
  HAVE_CERTS=1
fi

echo "== Service account"
gc iam service-accounts describe "$SA_EMAIL" >/dev/null 2>&1 ||
  gc iam service-accounts create "$SA" --display-name "Utopia Newspaper (Cloud Run)"
for s in "${SECRETS[@]}"; do
  retry gc secrets add-iam-policy-binding "$s" --member "serviceAccount:$SA_EMAIL" \
    --role roles/secretmanager.secretAccessor >/dev/null
done
retry gc storage buckets add-iam-policy-binding "gs://$BUCKET" --member "serviceAccount:$SA_EMAIL" \
  --role roles/storage.objectAdmin >/dev/null
for role in roles/datastore.user roles/datastore.indexAdmin; do
  retry gc projects add-iam-policy-binding "$PROJECT" --member "serviceAccount:$SA_EMAIL" \
    --role "$role" \
    --condition "title=${DB}-db,expression=resource.name == \"projects/${PROJECT}/databases/${DB}\"" >/dev/null
done
grep -qx "$SA_EMAIL" "$HERE/../lookup/writers" ||
  echo "!! $SA_EMAIL is not in deploy/lookup/writers: add it and redeploy the lookup service, or publishing fails" >&2

echo "== Cloud Run"
cat > "$ENVFILE" <<ENV
PUBLIC_ORIGIN: "https://${DOMAIN}"
MONGO_URI: "${MONGO_URI}"
SOFT_BINDING_URL: "${LOOKUP}"
SOFT_BINDING_AUTH: "google"
SIGNER: "env"
C2PA_SIGNING_ALG: "es256"
C2PA_CERT_CHAIN_FILE: "/secrets/c2pa-chain/chain.pem"
C2PA_PRIVATE_KEY_FILE: "/secrets/c2pa-key/key.pem"
STORE_ORIGINALS_ENABLED: "true"
CAWG_ROOT_FILE: "/secrets/cawg-root/root.pem"
CAWG_CRL_URL: "https://ca.utopia-world.dev/crl https://ca.utopia-world.dev/root.crl"
CAWG_CRL_PATH: "/tmp/cawg-issuing.crl:/tmp/cawg-root.crl"
AGENT_KEY_FILE: "/secrets/agent-key/key.pem"
ENV
published_keys newspaper newspaper-agent-key >> "$ENVFILE"
SET_SECRETS="/secrets/c2pa-chain/chain.pem=newspaper-claim-chain:latest,/secrets/c2pa-key/key.pem=newspaper-claim-key:latest,/secrets/cawg-root/root.pem=utopia-cawg-root:latest,/secrets/agent-key/key.pem=newspaper-agent-key:latest"
if [ -n "$HAVE_CERTS" ]; then
  echo 'AGENT_CHAIN_FILE: "/secrets/agent-chain/chain.pem"' >> "$ENVFILE"
  SET_SECRETS+=",/secrets/agent-chain/chain.pem=newspaper-publisher-certs:latest"
fi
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
  --env-vars-file "$ENVFILE" \
  --set-secrets "$SET_SECRETS" \
  --clear-volumes --clear-volume-mounts \
  --add-volume "name=posts,type=cloud-storage,bucket=${BUCKET},mount-options=uid=65534;gid=65534"  \
  --add-volume-mount "volume=posts,mount-path=/data/posts" \
  --labels "app=utopia-world,service=newspaper,commit=${NEWS}"

echo "== Domain mapping"
# DNS (Cloudflare, DNS only): newspaper CNAME ghs.googlehosted.com.
gc beta run domain-mappings describe --domain "$DOMAIN" --region "$REGION" >/dev/null 2>&1 ||
  gc beta run domain-mappings create --service "$SERVICE" --domain "$DOMAIN" --region "$REGION"

URL=$(gc run services describe "$SERVICE" --region "$REGION" --format 'value(status.url)')
echo "== Deployed: $URL (https://$DOMAIN)"
[ -n "$HAVE_CERTS" ] || echo "Nothing can be published yet: once https://$DOMAIN answers, run deploy/certify.sh newspaper, then this again."
