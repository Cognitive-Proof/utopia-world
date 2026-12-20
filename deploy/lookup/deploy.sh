#!/usr/bin/env bash
# Deploys Utopia World's shared C2PA soft-binding repository (services/lookup) to Cloud Run at
# https://lookup.utopia-world.dev.
#
#   deploy/lookup/deploy.sh
#
# Signers (Type-O, the Newspaper) store manifests, bindings and signed originals here; anyone can look a
# text up by its watermark or an excerpt, and fetch the manifest and original it finds. Writes are only
# for the service accounts listed in deploy/lookup/writers, by Google ID token. Scales to zero.
#
# Safe to re-run. Builds services/lookup at this repo's HEAD with Cloud Build. Makes, if missing:
#   - a Firestore Enterprise database `lookup` with MongoDB compatibility: manifests, bindings,
#     receipts and excerpt fingerprints; the service signs in with its own identity (OIDC)
#   - a private Cloud Storage bucket for the signed originals
#   - the secret lookup-receipt-secret (random), which signs the repository's receipts
#   - the service account utopia-lookup-runtime, limited to those
set -euo pipefail

PROJECT=utopia-world-identity
REGION=us-central1
SERVICE=utopia-lookup
DOMAIN=lookup.utopia-world.dev
DB=lookup
BUCKET=${PROJECT}-lookup-originals
REPO=utopia
SA=utopia-lookup-runtime
SA_EMAIL=${SA}@${PROJECT}.iam.gserviceaccount.com
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../services/lookup" && pwd)

gc() { gcloud --project "$PROJECT" --quiet "$@"; }
# A new service account takes a little while to show up in IAM.
retry() { for i in 1 2 3 4 5 6 7 8; do "$@" && return 0; echo "  retrying in 10s"; sleep 10; done; return 1; }

echo "== Image"
if [ -n "$(git -C "$SRC" status --porcelain -- .)" ]; then
  echo "$SRC has uncommitted changes; commit them first" >&2
  exit 1
fi
COMMIT=$(git -C "$SRC" log -1 --format=%h --abbrev=12 -- .)
IMAGE=${REGION}-docker.pkg.dev/${PROJECT}/${REPO}/utopia-lookup:${COMMIT}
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
MONGO_DB_URI="mongodb://${UID_}.${REGION}.firestore.goog:443/${DB}?loadBalanced=true&tls=true&retryWrites=false&authMechanism=MONGODB-OIDC&authMechanismProperties=ENVIRONMENT:gcp,TOKEN_RESOURCE:FIRESTORE"

echo "== Bucket gs://$BUCKET"
gc storage buckets describe "gs://$BUCKET" >/dev/null 2>&1 ||
  gc storage buckets create "gs://$BUCKET" --location "$REGION" --uniform-bucket-level-access \
    --public-access-prevention

echo "== Secret"
gc secrets describe lookup-receipt-secret >/dev/null 2>&1 ||
  openssl rand -base64 48 | tr -d '\n' | gc secrets create lookup-receipt-secret --replication-policy automatic --data-file=-

echo "== Service account"
gc iam service-accounts describe "$SA_EMAIL" >/dev/null 2>&1 ||
  gc iam service-accounts create "$SA" --display-name "Utopia lookup (Cloud Run)"
retry gc secrets add-iam-policy-binding lookup-receipt-secret --member "serviceAccount:$SA_EMAIL" \
  --role roles/secretmanager.secretAccessor >/dev/null
retry gc storage buckets add-iam-policy-binding "gs://$BUCKET" --member "serviceAccount:$SA_EMAIL" \
  --role roles/storage.objectAdmin >/dev/null
# Read and write that database, and create its indexes (the fingerprint store makes its own).
for role in roles/datastore.user roles/datastore.indexAdmin; do
  retry gc projects add-iam-policy-binding "$PROJECT" --member "serviceAccount:$SA_EMAIL" \
    --role "$role" \
    --condition "title=${DB}-db,expression=resource.name == \"projects/${PROJECT}/databases/${DB}\"" >/dev/null
done

echo "== Writers"
SCOPES='["store:manifests","store:bindings","store:originals","fetch:manifests"]'
ACCOUNTS=$(python3 -c "
import json, sys
lines = (l.strip() for l in open(sys.argv[2]))
print(json.dumps({l: json.loads(sys.argv[1]) for l in lines if l and not l.startswith('#')}))" "$SCOPES" "$HERE/writers")
echo "$ACCOUNTS"

echo "== Cloud Run"
ENVFILE=$(mktemp); trap 'rm -f "$ENVFILE"' EXIT
python3 - "$ENVFILE" <<PY
import json, sys
env = {
  "REPO_URI": "https://${DOMAIN}",
  "MONGO_DB_URI": "${MONGO_DB_URI}",
  # The originals; the server doesn't use the public bucket, which the plugin still asks for.
  "DATA_BUCKET_NAME": "${BUCKET}",
  "PUBLIC_BUCKET_NAME": "${BUCKET}",
  # Signers send ID tokens with their SOFT_BINDING_URL (this origin) as the audience.
  "SA_AUTH_AUDIENCE": "https://${DOMAIN}",
  "SA_AUTH_ACCOUNTS": json.dumps(json.loads('''${ACCOUNTS}''')),
}
with open(sys.argv[1], "w") as f:
  for k, v in env.items():
    f.write(f"{k}: {json.dumps(v)}\n")
PY
gc run deploy "$SERVICE" \
  --region "$REGION" \
  --image "${IMAGE%:*}@${DIGEST}" \
  --service-account "$SA_EMAIL" \
  --no-invoker-iam-check \
  --port 8080 \
  --cpu 1 --memory 1Gi \
  --min-instances 0 --max-instances 2 \
  --cpu-throttling \
  --execution-environment gen2 \
  --env-vars-file "$ENVFILE" \
  --set-secrets "RECEIPT_SECRET=lookup-receipt-secret:latest" \
  --labels "app=utopia-world,service=lookup,commit=${COMMIT}"

echo "== Domain mapping"
# DNS (Cloudflare, DNS only): lookup CNAME ghs.googlehosted.com.
gc beta run domain-mappings describe --domain "$DOMAIN" --region "$REGION" >/dev/null 2>&1 ||
  gc beta run domain-mappings create --service "$SERVICE" --domain "$DOMAIN" --region "$REGION"

URL=$(gc run services describe "$SERVICE" --region "$REGION" --format 'value(status.url)')
echo "== Deployed: $URL (https://$DOMAIN)"
