#!/usr/bin/env bash
# Deploys Type-O (Cognitive-Proof/utopia-type-o), the plain-text editor, to Cloud Run at
# https://type-o.utopia-world.dev.
#
#   deploy/type-o/deploy.sh
#
# Type-O signs texts with an external C2PA manifest and stores them in the lookup service
# (lookup.utopia-world.dev), which it writes to as utopia-type-o-runtime: that account must be in
# deploy/lookup/writers. A wallet holding a Utopia CA certificate can sign as the text's creator.
#
# Builds from the sibling checkouts' committed HEADs (context.sh): utopia-type-O,
# c2pa-signing-service-rust, consent-a-tron and two crates of did-com-o-tron. Safe to re-run. Makes, if
# missing:
#   - the secrets type-o-claim-key and type-o-claim-chain: Type-O's key and its certificate under the Utopia C2PA
#     root, from pki/private/c2pa/type-o.key and pki/c2pa/type-o.chain.pem. trust-list/tools/c2pa_ca.py makes both,
#     and renews the certificate; this then uploads the new chain. Validators trust it through Utopia's C2PA trust list
#   - the secret utopia-cawg-root (the Utopia CAWG identity root, public), the wallets' trust root
#   - the service account utopia-type-o-runtime, limited to those secrets
#
# Wallet sign-off keeps its sessions in memory and runs while the page waits, so: one instance, session
# affinity, CPU always allocated while it runs. It still scales to zero.
set -euo pipefail

PROJECT=utopia-world-identity
REGION=us-central1
SERVICE=utopia-type-o
DOMAIN=type-o.utopia-world.dev
LOOKUP=https://lookup.utopia-world.dev
REPO=utopia
SA=utopia-type-o-runtime
SA_EMAIL=${SA}@${PROJECT}.iam.gserviceaccount.com
HERE=$(cd "$(dirname "$0")" && pwd)
GH=$(cd "$HERE/../../.." && pwd)

gc() { gcloud --project "$PROJECT" --quiet "$@"; }
retry() { for i in 1 2 3 4 5 6 7 8; do "$@" && return 0; echo "  retrying in 10s"; sleep 10; done; return 1; }

echo "== Image"
CTX=$(mktemp -d); trap 'rm -rf "$CTX"' EXIT
COMMITS=$("$HERE/context.sh" "$CTX")
echo "$COMMITS"
TYPEO=$(echo "$COMMITS" | sed -n 's/^utopia-type-O=//p')
IMAGE=${REGION}-docker.pkg.dev/${PROJECT}/${REPO}/type-o:${TYPEO}
if ! gc artifacts docker images describe "$IMAGE" >/dev/null 2>&1; then
  gc builds submit "$CTX" --region "$REGION" --config "$HERE/../cloudbuild.yaml" --substitutions "_IMAGE=$IMAGE"
fi
DIGEST=$(gc artifacts docker images describe "$IMAGE" --format 'value(image_summary.digest)')
echo "image $IMAGE@$DIGEST"

echo "== Secrets"
secret() { # name file
  gc secrets describe "$1" >/dev/null 2>&1 ||
    gc secrets create "$1" --replication-policy automatic --data-file "$2"
}
CHAIN=$HERE/../../pki/c2pa/type-o.chain.pem
KEY=$HERE/../../pki/private/c2pa/type-o.key
if gc secrets describe type-o-claim-key >/dev/null 2>&1; then
  KEY_PUB=$(gc secrets versions access latest --secret type-o-claim-key | openssl pkey -pubout)
else
  KEY_PUB=$(openssl pkey -in "$KEY" -pubout)
fi
[ "$(openssl x509 -in "$CHAIN" -noout -pubkey)" = "$KEY_PUB" ] ||
  { echo "$CHAIN is not for Type-O's key" >&2; exit 1; }
openssl x509 -in "$CHAIN" -noout -checkend 2592000 >/dev/null ||
  echo "!! Type-O's certificate ends within 30 days: renew it with trust-list/tools/c2pa_ca.py" >&2
secret type-o-claim-key "$KEY"
secret type-o-claim-chain "$CHAIN"
# A renewed certificate, for the same key
gc secrets versions access latest --secret type-o-claim-chain | cmp -s - "$CHAIN" ||
  gc secrets versions add type-o-claim-chain --data-file "$CHAIN"
secret utopia-cawg-root "$HERE/../../pki/utopia-cawg-identity-root-g1.pem"

echo "== Service account"
gc iam service-accounts describe "$SA_EMAIL" >/dev/null 2>&1 ||
  gc iam service-accounts create "$SA" --display-name "Type-O (Cloud Run)"
for s in type-o-claim-chain type-o-claim-key utopia-cawg-root; do
  retry gc secrets add-iam-policy-binding "$s" --member "serviceAccount:$SA_EMAIL" \
    --role roles/secretmanager.secretAccessor >/dev/null
done
grep -qx "$SA_EMAIL" "$HERE/../lookup/writers" ||
  echo "!! $SA_EMAIL is not in deploy/lookup/writers: add it and redeploy the lookup service, or signing fails" >&2

echo "== Cloud Run"
ENVFILE=$(mktemp); trap 'rm -rf "$CTX" "$ENVFILE"' EXIT
cat > "$ENVFILE" <<ENV
PUBLIC_ORIGIN: "https://${DOMAIN}"
SOFT_BINDING_URL: "${LOOKUP}"
SOFT_BINDING_AUTH: "google"
SIGNER: "env"
C2PA_SIGNING_ALG: "es256"
C2PA_CERT_CHAIN_FILE: "/secrets/c2pa-chain/chain.pem"
C2PA_PRIVATE_KEY_FILE: "/secrets/c2pa-key/key.pem"
STORE_ORIGINALS_ENABLED: "true"
CAWG_ROOT_FILE: "/secrets/cawg-root/root.pem"
ENV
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
  --set-secrets "/secrets/c2pa-chain/chain.pem=type-o-claim-chain:latest,/secrets/c2pa-key/key.pem=type-o-claim-key:latest,/secrets/cawg-root/root.pem=utopia-cawg-root:latest" \
  --labels "app=utopia-world,service=type-o,commit=${TYPEO}"

echo "== Domain mapping"
# DNS (Cloudflare, DNS only): type-o CNAME ghs.googlehosted.com.
gc beta run domain-mappings describe --domain "$DOMAIN" --region "$REGION" >/dev/null 2>&1 ||
  gc beta run domain-mappings create --service "$SERVICE" --domain "$DOMAIN" --region "$REGION"

URL=$(gc run services describe "$SERVICE" --region "$REGION" --format 'value(status.url)')
echo "== Deployed: $URL (https://$DOMAIN)"
