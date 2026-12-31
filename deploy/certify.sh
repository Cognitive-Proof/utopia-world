#!/usr/bin/env bash
# Gets the Utopia CA certificate for a service's Ed25519 key, and keeps the chain in Secret Manager: the key a registry
# signs its records with, or the Newspaper's publisher key.
#
#   deploy/certify.sh consent|film-registry|no-ai|newspaper
#
# The service must already answer at https://<name>.utopia-world.dev: the CA reads its DID document there and checks
# that the key is listed. Then run its deploy.sh again.
set -euo pipefail
NAME=${1:?usage: certify.sh consent|film-registry|no-ai|newspaper}
case "$NAME" in
  consent|film-registry|no-ai) KEY_SECRET=$NAME-issuer-key CERTS_SECRET=$NAME-issuer-certs ;;
  newspaper) KEY_SECRET=newspaper-agent-key CERTS_SECRET=newspaper-publisher-certs ;;
  *) echo "no service $NAME" >&2; exit 1 ;;
esac
PROJECT=utopia-world-identity
CA=https://ca.utopia-world.dev
HOST=${NAME}.utopia-world.dev
HERE=$(cd "$(dirname "$0")" && pwd)
# Its main branch: agent-framework's enroll-wallet can't open HTTPS connections yet
CA_SRC=${CA_SRC:-$(cd "$HERE/../../ca-example-cawg" && pwd)}
ROOT=$HERE/../pki/utopia-cawg-identity-root-g1.pem
DID=did:web:$HOST
umask 077
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
# macOS's own can't read Ed25519 keys
OPENSSL="${OPENSSL:-$(brew --prefix openssl@3 2>/dev/null)/bin/openssl}"
[ -x "$OPENSSL" ] || OPENSSL=openssl
gc() { gcloud --project "$PROJECT" --quiet "$@"; }

[ "$(curl -fsS "https://$HOST/.well-known/did.json" | python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])')" = "$DID" ] ||
  { echo "$DID isn't published yet" >&2; exit 1; }
(cd "$CA_SRC" && cargo build -q --bin enroll-wallet)
gc secrets versions access latest --secret "$KEY_SECRET" > "$TMP/key.pem"
curl -fsS -X POST "$CA/api/invitations" -H 'content-type: application/json' -d '{}' |
  python3 -c 'import json,sys; sys.stdout.write(json.load(sys.stdin)["url"])' > "$TMP/invitation"
"$CA_SRC/target/debug/enroll-wallet" enroll --invitation "$(cat "$TMP/invitation")" --agent "$DID" \
  --key "$TMP/key.pem" --out "$TMP/out"
CHAIN=$(ls "$TMP"/out/*chain*.pem | head -1)

# The chain is for our key and from our root
LEAF_KEY=$("$OPENSSL" x509 -in "$CHAIN" -noout -pubkey | "$OPENSSL" pkey -pubin -outform DER | "$OPENSSL" dgst -sha256)
OUR_KEY=$("$OPENSSL" pkey -in "$TMP/key.pem" -pubout -outform DER | "$OPENSSL" dgst -sha256)
[ "$LEAF_KEY" = "$OUR_KEY" ] || { echo "the certificate is for another key" >&2; exit 1; }
"$OPENSSL" x509 -in "$CHAIN" > "$TMP/leaf.pem"
# The CA issues from an intermediate, which is in the chain
"$OPENSSL" verify -purpose any -CAfile "$ROOT" -untrusted "$CHAIN" "$TMP/leaf.pem"
"$OPENSSL" x509 -in "$TMP/leaf.pem" -noout -subject -serial -enddate

gc secrets describe "$CERTS_SECRET" >/dev/null 2>&1 || gc secrets create "$CERTS_SECRET" --replication-policy automatic
gc secrets versions add "$CERTS_SECRET" --data-file="$CHAIN"
echo "now run deploy/$NAME/deploy.sh to publish it"
