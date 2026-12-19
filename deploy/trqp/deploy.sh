#!/usr/bin/env bash
# Deploys one TRQP trust registry to Cloud Run. Utopia runs several; each is
# described by registries/<name>.json and served at https://<name>.utopia-world.dev.
#
#   deploy/trqp/deploy.sh <name> [path to a cawg-trqp-verifier-ts checkout]
#
# Safe to re-run. Per registry it makes:
#   - a Firestore Enterprise database <name> with MongoDB compatibility (free tier for the first)
#   - a secret <name>-admin-token (the admin page's bearer token), if missing
#   - a service account that reaches only that database, over MongoDB OIDC (no password)
#   - the Cloud Run service <name> and its domain mapping
# The server is cawg-trqp-verifier-ts's scripts/start_registry.ts (time-aware grants, admin page at
# /registry/ui/). The CA's deploy script sets up the builder account and the image repository.
set -euo pipefail

NAME=${1:?usage: deploy.sh <registry name> [cawg-trqp-verifier-ts checkout]}
PROJECT=utopia-world-identity
REGION=us-central1
REPO=utopia
DOMAIN=${NAME}.utopia-world.dev
HERE=$(cd "$(dirname "$0")" && pwd)
CONFIG=$HERE/registries/${NAME}.json
SRC=${2:-$(cd "$HERE/../../../trqp/cawg-trqp-verifier-ts" && pwd)}
SA=$(echo "${NAME}-run" | cut -c1-30)
SA_EMAIL=${SA}@${PROJECT}.iam.gserviceaccount.com
TOKEN_SECRET=${NAME}-admin-token

gc() { gcloud --project "$PROJECT" --quiet "$@"; }
# A new service account takes a little while to show up in IAM.
retry() { for i in 1 2 3 4 5 6 7 8; do "$@" && return 0; echo "  retrying in 10s"; sleep 10; done; return 1; }

[ -f "$CONFIG" ] || { echo "no registry config at $CONFIG" >&2; exit 1; }
python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$CONFIG"

echo "== Image"
if [ -n "$(git -C "$SRC" status --porcelain)" ]; then
  echo "$SRC has uncommitted changes; commit them first" >&2
  exit 1
fi
COMMIT=$(git -C "$SRC" rev-parse --short=12 HEAD)
IMAGE=${REGION}-docker.pkg.dev/${PROJECT}/${REPO}/trqp-registry:${COMMIT}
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
  gc firestore databases update --database "$NAME" --delete-protection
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
# Stateless (grants live in Firestore), so it scales to zero. The config and the connection string
# hold commas, so they go in through an env-vars file.
ENVFILE=$(mktemp); trap 'rm -f "$ENVFILE"' EXIT
python3 - "$CONFIG" "$MONGO_URI" "$NAME" > "$ENVFILE" <<'PY'
import json, sys
config, uri, name = sys.argv[1:]
env = {"REGISTRY_CONFIG_JSON": json.dumps(json.load(open(config)), separators=(",", ":")),
       "MONGO_URI": uri, "MONGO_DB_NAME": name}
for k, v in env.items():
    print(f"{k}: {json.dumps(v)}")
PY
gc run deploy "$NAME" \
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
