#!/usr/bin/env bash
# Deploys one TRQP trust registry to Cloud Run. Utopia runs several; each has its own
# repo, Cognitive-Proof/<name>-trqp (its server and its registry.json), and is served at
# https://<name>.utopia-world.dev.
#
#   deploy/trqp/deploy.sh <name> [path to the <name>-trqp checkout]
#
# Safe to re-run. Per registry it makes:
#   - a Firestore Enterprise database <name> with MongoDB compatibility (free tier for the first)
#   - a secret <name>-admin-token (the admin page's bearer token), if missing
#   - a service account that reaches only that database, over MongoDB OIDC (no password)
#   - the Cloud Run service <name> and its domain mapping
# The image comes from the registry's repo (built on @cognitiveproof/cawg-trqp and its admin plugin:
# time-aware grants, admin page at /registry/ui/), with its registry.json inside. The CA's deploy
# script sets up the builder account and the image repository.
set -euo pipefail

NAME=${1:?usage: deploy.sh <registry name> [<name>-trqp checkout]}
PROJECT=utopia-world-identity
REGION=us-central1
REPO=utopia
DOMAIN=${NAME}.utopia-world.dev
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=${2:-$(cd "$HERE/../../../${NAME}-trqp" && pwd)}
SA=$(echo "${NAME}-run" | cut -c1-30)
SA_EMAIL=${SA}@${PROJECT}.iam.gserviceaccount.com
TOKEN_SECRET=${NAME}-admin-token

gc() { gcloud --project "$PROJECT" --quiet "$@"; }
# A new service account takes a little while to show up in IAM.
retry() { for i in 1 2 3 4 5 6 7 8; do "$@" && return 0; echo "  retrying in 10s"; sleep 10; done; return 1; }

python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$SRC/registry.json"

echo "== Image"
if [ -n "$(git -C "$SRC" status --porcelain)" ]; then
  echo "$SRC has uncommitted changes; commit them first" >&2
  exit 1
fi
COMMIT=$(git -C "$SRC" rev-parse --short=12 HEAD)
IMAGE=${REGION}-docker.pkg.dev/${PROJECT}/${REPO}/${NAME}-trqp:${COMMIT}
if ! gc artifacts docker images describe "$IMAGE" >/dev/null 2>&1; then
  gc builds submit "$SRC" --region "$REGION" --config "$HERE/../cloudbuild.yaml" --substitutions "_IMAGE=$IMAGE"
fi
DIGEST=$(gc artifacts docker images describe "$IMAGE" --format 'value(image_summary.digest)')
echo "image $IMAGE@$DIGEST"

echo "== Firestore database $NAME"
gc services enable firestore.googleapis.com
if ! gc firestore databases describe --database "$NAME" >/dev/null 2>&1; then
  gc firestore databases create --database "$NAME" --edition enterprise --location "$REGION" \
    --enable-mongodb-compatible-data-access
  # Right after creation Firestore can refuse an update as a concurrent change; try again.
  retry gc firestore databases update --database "$NAME" --delete-protection
fi
UID_=$(gc firestore databases describe --database "$NAME" --format 'value(uid)')
MONGO_URI="mongodb://${UID_}.${REGION}.firestore.goog:443/${NAME}?loadBalanced=true&tls=true&retryWrites=false&authMechanism=MONGODB-OIDC&authMechanismProperties=ENVIRONMENT:gcp,TOKEN_RESOURCE:FIRESTORE"

echo "== Admin token"
gc secrets describe "$TOKEN_SECRET" >/dev/null 2>&1 ||
  openssl rand -base64 36 | tr -d '\n=' | tr '+/' '-_' |
    gc secrets create "$TOKEN_SECRET" --replication-policy automatic --data-file=-

echo "== Service account"
gc iam service-accounts describe "$SA_EMAIL" >/dev/null 2>&1 ||
  gc iam service-accounts create "$SA" --display-name "TRQP registry ${NAME} (Cloud Run)"
retry gc secrets add-iam-policy-binding "$TOKEN_SECRET" --member "serviceAccount:$SA_EMAIL" \
  --role roles/secretmanager.secretAccessor >/dev/null
# Read and write this registry's database only.
retry gc projects add-iam-policy-binding "$PROJECT" --member "serviceAccount:$SA_EMAIL" \
  --role roles/datastore.user \
  --condition "title=${NAME}-db,expression=resource.name == \"projects/${PROJECT}/databases/${NAME}\"" >/dev/null

echo "== Cloud Run"
# Stateless (grants live in Firestore), so it scales to zero. The connection string holds commas,
# so it goes in through an env-vars file.
ENVFILE=$(mktemp); trap 'rm -f "$ENVFILE"' EXIT
printf 'MONGO_URI: "%s"\nMONGO_DB_NAME: "%s"\n' "$MONGO_URI" "$NAME" > "$ENVFILE"
# New database access takes a minute or two to work, and the service needs it to start.
retry gc run deploy "$NAME" \
  --region "$REGION" \
  --image "${IMAGE%:*}@${DIGEST}" \
  --service-account "$SA_EMAIL" \
  --no-invoker-iam-check \
  --port 8080 \
  --cpu 1 --memory 512Mi \
  --min-instances 0 --max-instances 2 \
  --env-vars-file "$ENVFILE" \
  --set-secrets "ADMIN_TOKEN=${TOKEN_SECRET}:latest" \
  --labels "app=utopia-world,service=trqp,registry=${NAME},commit=${COMMIT}"

echo "== Domain mapping"
# DNS (Cloudflare, DNS only): <name> CNAME ghs.googlehosted.com.
gc beta run domain-mappings describe --domain "$DOMAIN" --region "$REGION" >/dev/null 2>&1 ||
  gc beta run domain-mappings create --service "$NAME" --domain "$DOMAIN" --region "$REGION"

URL=$(gc run services describe "$NAME" --region "$REGION" --format 'value(status.url)')
echo "== Deployed: $URL (https://$DOMAIN)"
echo "Admin page: https://$DOMAIN/registry/ui/  token: gcloud secrets versions access latest --secret $TOKEN_SECRET --project $PROJECT"
