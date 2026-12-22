#!/usr/bin/env bash
# Gets the Utopia CA certificate for a Phase 4 issuer's key and keeps the chain in Secret Manager.
#
#   deploy/phase4/certify.sh citizens|hospital
#
# The service must already answer at https://<name>.utopia-world.dev: the CA reads its DID document there and checks that
# the key is listed. The key is in a private temporary folder only while this runs. Then run deploy.sh again.
set -euo pipefail
NAME=${1:?usage: certify.sh citizens|hospital}
case "$NAME" in citizens|hospital) ;; *) echo "no issuer $NAME" >&2; exit 1 ;; esac
PROJECT=utopia-world-identity
CA=https://ca.utopia-world.dev
HERE=$(cd "$(dirname "$0")" && pwd)
CA_SRC=$(cd "$HERE/../../../ca-example-cawg" && pwd)
ROOT=$HERE/../../pki/utopia-cawg-identity-root-g1.pem
DID=did:web:${NAME}.utopia-world.dev
umask 077
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
gc() { gcloud --project "$PROJECT" --quiet "$@"; }

[ "$(curl -fsS "https://${NAME}.utopia-world.dev/.well-known/did.json" | python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])')" = "$DID" ] ||
  { echo "$DID isn't published yet" >&2; exit 1; }
(cd "$CA_SRC" && cargo build -q --bin enroll-wallet)
gc secrets versions access latest --secret "${NAME}-issuer-key" > "$TMP/key.pem"
curl -fsS -X POST "$CA/api/invitations" -H 'content-type: application/json' -d '{}' |
  python3 -c 'import json,sys; sys.stdout.write(json.load(sys.stdin)["url"])' > "$TMP/invitation"
"$CA_SRC/target/debug/enroll-wallet" enroll --invitation "$(cat "$TMP/invitation")" --agent "$DID" \
  --key "$TMP/key.pem" --key-type p256 --out "$TMP/out"
CHAIN=$(ls "$TMP"/out/*chain*.pem | head -1)

# The chain is for our key and from our root
LEAF_KEY=$(openssl x509 -in "$CHAIN" -noout -pubkey | openssl pkey -pubin -outform DER | openssl dgst -sha256)
OUR_KEY=$(openssl pkey -in "$TMP/key.pem" -pubout -outform DER | openssl dgst -sha256)
[ "$LEAF_KEY" = "$OUR_KEY" ] || { echo "the certificate is for another key" >&2; exit 1; }
openssl x509 -in "$CHAIN" > "$TMP/leaf.pem"
openssl verify -purpose any -CAfile "$ROOT" "$TMP/leaf.pem"
openssl x509 -in "$TMP/leaf.pem" -noout -subject -serial -enddate

SECRET=${NAME}-issuer-certs
gc secrets describe "$SECRET" >/dev/null 2>&1 || gc secrets create "$SECRET" --replication-policy automatic
gc secrets versions add "$SECRET" --data-file="$CHAIN"
echo "now run deploy/phase4/deploy.sh $NAME to publish it"
