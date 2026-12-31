#!/usr/bin/env bash
# Deploys the Utopia Certificate Authority (ca-example-cawg) to Cloud Run.
#
#   deploy/ca/deploy.sh [path to a ca-example-cawg checkout]
#
# Safe to re-run: each step skips what already exists. Builds the checkout's
# HEAD with Cloud Build, tags the image with the commit, and deploys it.
# Back up the state first, and see how to roll back: deploy/ca/README.md.
#
# SIMULATED_PERSON=1 turns on the offers at /person (a verified person, a
# professional name, an AUTRA member). Their checks are simulated: test only.
#
# Secrets it expects in Secret Manager (created by hand, never in git):
#   utopia-cawg-identity-root-g1-key   root private key (PEM, PKCS#8)
#   utopia-cawg-identity-root-g1-cert  root certificate (PEM), also in pki/
#   resend-api-key                     Resend key, sending only, utopia-world.dev
set -euo pipefail

PROJECT=utopia-world-identity
REGION=us-central1
SERVICE=utopia-ca
ORIGIN=https://ca.utopia-world.dev
EMAIL_FROM="Utopia Certificate Authority <ca@utopia-world.dev>"
REPO=utopia                                   # Artifact Registry repository
BUCKET=${PROJECT}-ca-data                     # the CA's DATA_DIR
SA=utopia-ca-runtime
SA_EMAIL=${SA}@${PROJECT}.iam.gserviceaccount.com
BUILDER=utopia-builder
BUILDER_EMAIL=${BUILDER}@${PROJECT}.iam.gserviceaccount.com
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=${1:-$(cd "$(dirname "$0")/../../../ca-example-cawg" && pwd)}

gc() { gcloud --project "$PROJECT" --quiet "$@"; }
# A new service account takes a little while to show up in IAM.
retry() { for i in 1 2 3 4 5 6 7 8; do "$@" && return 0; echo "  retrying in 10s"; sleep 10; done; return 1; }

echo "== APIs"
gc services enable run.googleapis.com artifactregistry.googleapis.com \
  cloudbuild.googleapis.com secretmanager.googleapis.com iam.googleapis.com

echo "== Artifact Registry"
gc artifacts repositories describe "$REPO" --location "$REGION" >/dev/null 2>&1 ||
  gc artifacts repositories create "$REPO" --location "$REGION" --repository-format docker \
    --description "Utopia World service images"

echo "== Build service account"
# Cloud Build runs as this account: the project has no default Compute one.
gc iam service-accounts describe "$BUILDER_EMAIL" >/dev/null 2>&1 ||
  gc iam service-accounts create "$BUILDER" --display-name "Utopia image builds (Cloud Build)"
retry gc projects add-iam-policy-binding "$PROJECT" --member "serviceAccount:$BUILDER_EMAIL" \
  --role roles/logging.logWriter --condition None >/dev/null
retry gc artifacts repositories add-iam-policy-binding "$REPO" --location "$REGION" \
  --member "serviceAccount:$BUILDER_EMAIL" --role roles/artifactregistry.writer >/dev/null
gc storage buckets describe "gs://${PROJECT}_cloudbuild" >/dev/null 2>&1 ||
  gc storage buckets create "gs://${PROJECT}_cloudbuild" --location US --uniform-bucket-level-access
retry gc storage buckets add-iam-policy-binding "gs://${PROJECT}_cloudbuild" \
  --member "serviceAccount:$BUILDER_EMAIL" --role roles/storage.objectViewer >/dev/null

echo "== Image"
COMMIT=$(git -C "$SRC" rev-parse --short=12 HEAD)
if [ -n "$(git -C "$SRC" status --porcelain)" ]; then
  echo "$SRC has uncommitted changes; commit them first" >&2
  exit 1
fi
IMAGE=${REGION}-docker.pkg.dev/${PROJECT}/${REPO}/ca-example-cawg:${COMMIT}
if ! gc artifacts docker images describe "$IMAGE" >/dev/null 2>&1; then
  gc builds submit "$SRC" --region "$REGION" --config "$HERE/../cloudbuild.yaml" \
    --substitutions "_IMAGE=$IMAGE"
fi
DIGEST=$(gc artifacts docker images describe "$IMAGE" --format 'value(image_summary.digest)')
echo "image $IMAGE@$DIGEST"

echo "== State bucket"
gc storage buckets describe "gs://$BUCKET" >/dev/null 2>&1 ||
  gc storage buckets create "gs://$BUCKET" --location "$REGION" \
    --uniform-bucket-level-access --public-access-prevention

echo "== Service account"
gc iam service-accounts describe "$SA_EMAIL" >/dev/null 2>&1 ||
  gc iam service-accounts create "$SA" --display-name "Utopia CA (Cloud Run)"
for s in utopia-cawg-identity-root-g1-key utopia-cawg-identity-root-g1-cert resend-api-key; do
  retry gc secrets add-iam-policy-binding "$s" --member "serviceAccount:$SA_EMAIL" \
    --role roles/secretmanager.secretAccessor >/dev/null
done
retry gc storage buckets add-iam-policy-binding "gs://$BUCKET" --member "serviceAccount:$SA_EMAIL" \
  --role roles/storage.objectUser >/dev/null

echo "== Cloud Run"
# One instance at most, since state is one JSON file, and none when idle: an
# enrollment runs while the wallet's WebSocket is open, which counts as a
# request, and invitations no wallet took yet are kept in the bucket (needs
# ca-example-cawg#5). The org forbids allUsers, so the service is made public
# with --no-invoker-iam-check instead.
gc run deploy "$SERVICE" \
  --region "$REGION" \
  --image "${IMAGE%:*}@${DIGEST}" \
  --service-account "$SA_EMAIL" \
  --no-invoker-iam-check \
  --port 8080 \
  --cpu 1 --memory 512Mi \
  --min-instances 0 --max-instances 1 \
  --cpu-throttling \
  --session-affinity \
  --timeout 3600 \
  --execution-environment gen2 \
  --set-env-vars "^|^PUBLIC_ORIGIN=${ORIGIN}|EMAIL_FROM=${EMAIL_FROM}|DATA_DIR=/data|CA_CERT=/secrets/root-cert/root.pem|CA_KEY=/secrets/root-key/root.key|SIMULATED_PERSON=1|RUST_LOG=info,didcomm=warn" \
  --set-secrets "RESEND_API_KEY=resend-api-key:latest,/secrets/root-cert/root.pem=utopia-cawg-identity-root-g1-cert:latest,/secrets/root-key/root.key=utopia-cawg-identity-root-g1-key:latest" \
  --add-volume "name=data,type=cloud-storage,bucket=${BUCKET},mount-options=uid=10001;gid=10001" \
  --add-volume-mount "volume=data,mount-path=/data" \
  --labels "app=utopia-world,service=ca,commit=${COMMIT}"

echo "== Domain mapping"
# utopia-world.dev is verified in Search Console for the deploying account.
# DNS (Cloudflare, DNS only): ca CNAME ghs.googlehosted.com.
gc beta run domain-mappings describe --domain "${ORIGIN#https://}" --region "$REGION" >/dev/null 2>&1 ||
  gc beta run domain-mappings create --service "$SERVICE" --domain "${ORIGIN#https://}" --region "$REGION"

URL=$(gc run services describe "$SERVICE" --region "$REGION" --format 'value(status.url)')
echo "== Deployed: $URL (public origin $ORIGIN)"
