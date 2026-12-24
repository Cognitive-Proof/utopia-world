#!/usr/bin/env bash
# Deploys the Consent Registry (Cognitive-Proof/utopia-consent) to Cloud Run at https://consent.utopia-world.dev.
#
#   deploy/consent/deploy.sh
#
# The address is for good: every photo signed there has a link to its record.
#
# People ask each other for consent to a photo and sign with a certificate from the Utopia CA or a Citizen Card. Driving
# licences aren't taken: the DMV's don't allow their holders to agree to a consent yet.
#
# Builds from the sibling checkouts' committed HEADs (context.sh). Safe to re-run. Makes, if missing:
#   - a Firestore Enterprise database `consent` with MongoDB compatibility; the service signs in with its own identity
#   - a private bucket for the photos
#   - secrets from pki/private/consent (make-claim-pki.sh): consent-claim-key and consent-claim-certs (the C2PA claim
#     signer, under a test root) and consent-issuer-key (the registry's own key, in its DID document)
#   - the service account utopia-consent-runtime, limited to those and the secret resend-api-key (deploy/ca/deploy.sh)
#
# The secret consent-issuer-certs is optional: the Utopia CA chain for consent-issuer-key, with which the registry signs
# its records. The CA reads the key from the live DID document, so: deploy, run certify.sh, deploy again.
#
# Sign-ins and signings in progress are in memory: one instance, CPU always allocated while it runs. It scales to zero,
# which signs people out.
set -euo pipefail

PROJECT=utopia-world-identity
REGION=us-central1
SERVICE=utopia-consent
DOMAIN=consent.utopia-world.dev
EMAIL_FROM="Utopia Consent Registry <consent@utopia-world.dev>"
DB=consent
BUCKET=${PROJECT}-consent-photos
REPO=utopia
SA=utopia-consent-runtime
SA_EMAIL=${SA}@${PROJECT}.iam.gserviceaccount.com
HERE=$(cd "$(dirname "$0")" && pwd)
PKI=$(cd "$HERE/../../pki" && pwd)

gc() { gcloud --project "$PROJECT" --quiet "$@"; }
retry() { for i in 1 2 3 4 5 6 7 8; do "$@" && return 0; echo "  retrying in 10s"; sleep 10; done; return 1; }

echo "== Image"
CTX=$(mktemp -d); ENVFILE=$(mktemp); trap 'rm -rf "$CTX" "$ENVFILE"' EXIT
COMMITS=$("$HERE/context.sh" "$CTX")
echo "$COMMITS"
# The three repos change apart, so the tag is of them all
TAG=$(echo "$COMMITS" | openssl dgst -sha256 | sed 's/.*= *//' | cut -c1-12)
COMMIT=$(echo "$COMMITS" | sed -n 's/^utopia-consent=//p')
IMAGE=${REGION}-docker.pkg.dev/${PROJECT}/${REPO}/consent:${COMMIT}-${TAG}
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
have() { gc secrets describe "$1" >/dev/null 2>&1; }
have resend-api-key || { echo "the secret resend-api-key is missing: see deploy/ca/deploy.sh" >&2; exit 1; }
if ! have consent-claim-key || ! have consent-claim-certs || ! have consent-issuer-key || [ ! -f "$PKI/private/consent/claim-root.pem" ]; then
  if have consent-claim-key || have consent-claim-certs || have consent-issuer-key; then
    [ -f "$PKI/private/consent/claim-chain.pem" ] || { echo "pki/private/consent is missing here, but its secrets exist: restore it first" >&2; exit 1; }
  fi
  "$HERE/make-claim-pki.sh"
fi
secret() { have "$1" || gc secrets create "$1" --replication-policy automatic --data-file "$2"; }
secret consent-claim-key "$PKI/private/consent/claim.key"
secret consent-claim-certs "$PKI/private/consent/claim-chain.pem"
secret consent-issuer-key "$PKI/private/consent/issuer.key"
SECRETS=(consent-claim-key consent-claim-certs consent-issuer-key resend-api-key)
SET="PKI_CLAIM_SIGNER_KEY=consent-claim-key:latest,PKI_CLAIM_SIGNER_CHAIN_PEM=consent-claim-certs:latest,PKI_CONSENT_REGISTRY_KEY=consent-issuer-key:latest,RESEND_API_KEY=resend-api-key:latest"
if have consent-issuer-certs; then
  SECRETS+=(consent-issuer-certs)
  SET+=",PKI_CONSENT_REGISTRY_CHAIN_PEM=consent-issuer-certs:latest"
fi

echo "== Service account"
gc iam service-accounts describe "$SA_EMAIL" >/dev/null 2>&1 ||
  gc iam service-accounts create "$SA" --display-name "Utopia Consent Registry (Cloud Run)"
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

echo "== Cloud Run"
pem() { echo "$1: |"; sed 's/^/  /' "$2"; }
{
  echo "CONSENT_REGISTRY_URL: \"https://${DOMAIN}\""
  echo "MONGODB_URI: \"${MONGO_URI}\""
  echo "MONGODB_DB: \"${DB}\""
  echo "GCS_BUCKET: \"${BUCKET}\""
  echo "EMAIL_FROM: \"${EMAIL_FROM}\""
  pem PKI_CAWG_ROOT_PEM "$PKI/utopia-cawg-identity-root-g1.pem"
  pem PKI_C2PA_ROOT_PEM "$PKI/private/consent/claim-root.pem"
} > "$ENVFILE"
gc run deploy "$SERVICE" \
  --region "$REGION" \
  --image "${IMAGE%:*}@${DIGEST}" \
  --service-account "$SA_EMAIL" \
  --no-invoker-iam-check \
  --port 8080 \
  --cpu 1 --memory 1Gi \
  --timeout 3600 \
  --min-instances 0 --max-instances 1 \
  --no-cpu-throttling \
  --execution-environment gen2 \
  --env-vars-file "$ENVFILE" \
  --set-secrets "$SET" \
  --labels "app=utopia-world,service=consent,commit=${COMMIT}"

echo "== Domain mapping"
# DNS (Cloudflare, DNS only): consent CNAME ghs.googlehosted.com.
gc beta run domain-mappings describe --domain "$DOMAIN" --region "$REGION" >/dev/null 2>&1 ||
  gc beta run domain-mappings create --service "$SERVICE" --domain "$DOMAIN" --region "$REGION"

URL=$(gc run services describe "$SERVICE" --region "$REGION" --format 'value(status.url)')
echo "== Deployed: $URL (https://$DOMAIN)"
have consent-issuer-certs || echo "Its records aren't signed yet: once https://$DOMAIN answers, run deploy/consent/certify.sh, then this again."
