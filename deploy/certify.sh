#!/usr/bin/env bash
# Gets the Utopia CA certificate for the key a service signs with (a registry's records, the Newspaper's publisher
# identity, an issuer's credentials), and keeps the key and its chain in Secret Manager.
#
#   deploy/certify.sh consent|film-registry|no-ai|newspaper|citizens|hospital
#
# The service must already answer at https://<name>.utopia-world.dev: the CA reads its DID document there and checks
# that the key is listed.
#
# The CA certifies a key once, so every certificate after the first needs a new key:
#   1. The first run makes the key, in the secret <key secret>-next, adds its public half to pki/<name>.jwks.json, and
#      stops. Commit that file and run the service's deploy.sh: the DID document then lists every key in it, the old ones
#      too, with their certificates, because what they signed is checked against it.
#   2. Once the live DID document lists the new key, the next run gets its certificate, and makes both the current ones.
# Then run the service's deploy.sh again. Don't take a key out of the file while anything it signed is in use.
#
# Never put a new key in <key secret> by hand: the service would stop listing the old one.
set -euo pipefail
USAGE="usage: certify.sh consent|film-registry|no-ai|newspaper|citizens|hospital"
NAME=${1:?$USAGE}
TYPE=ed25519 DEPLOY=deploy/$NAME/deploy.sh KEY_SECRET=$NAME-issuer-key CERTS_SECRET=$NAME-issuer-certs
case "$NAME" in
  consent|film-registry|no-ai) ;;
  newspaper) KEY_SECRET=newspaper-agent-key CERTS_SECRET=newspaper-publisher-certs ;;
  citizens|hospital) TYPE=p256 DEPLOY="deploy/phase4/deploy.sh $NAME" ;;
  *) echo "no service $NAME; $USAGE" >&2; exit 1 ;;
esac
NEXT_SECRET=$KEY_SECRET-next
PROJECT=utopia-world-identity
CA=https://ca.utopia-world.dev
HOST=${NAME}.utopia-world.dev
HERE=$(cd "$(dirname "$0")" && pwd)
PKI=$(cd "$HERE/../pki" && pwd)
# Its main branch: agent-framework's enroll-wallet can't open HTTPS connections yet
CA_SRC=${CA_SRC:-$(cd "$HERE/../../ca-example-cawg" && pwd)}
ROOT=$PKI/utopia-cawg-identity-root-g1.pem
JWKS=$PKI/$NAME.jwks.json
# Certificates as they were issued (ignored by git). If a run fails after that, the next one goes on from here: the CA
# won't issue another for the same key.
ISSUED=$PKI/private/$NAME/issued
DID=did:web:$HOST
umask 077
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
# macOS's own can't read Ed25519 keys
OPENSSL="${OPENSSL:-$(brew --prefix openssl@3 2>/dev/null)/bin/openssl}"
[ -x "$OPENSSL" ] || OPENSSL=openssl
gc() { gcloud --project "$PROJECT" --quiet "$@"; }
have() { gc secrets describe "$1" >/dev/null 2>&1; }
put() { # secret file: its new value
  if have "$1"; then gc secrets versions add "$1" --data-file="$2"
  else gc secrets create "$1" --replication-policy automatic --data-file="$2"; fi
}
public() { "$OPENSSL" pkey -in "$1" -pubout -outform DER -out "$2"; } # key.pem key.der
is_for() { # chain.pem key.der: the leaf, which comes first, is for that key
  "$OPENSSL" x509 -in "$1" -noout -pubkey | "$OPENSSL" pkey -pubin -outform DER | cmp -s - "$2"
}
listed() { python3 "$HERE/issuer_keys.py" listed "$TMP/did.json" "$1"; }

curl -fsS "https://$HOST/.well-known/did.json" > "$TMP/did.json"
[ "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["id"])' "$TMP/did.json")" = "$DID" ] ||
  { echo "$DID isn't published yet" >&2; exit 1; }
gc secrets versions access latest --secret "$KEY_SECRET" > "$TMP/key.pem"
public "$TMP/key.pem" "$TMP/key.der"
KID=$(listed "$TMP/key.der") ||
  { echo "$DID doesn't list the key in $KEY_SECRET: run $DEPLOY first" >&2; exit 1; }

# Has the CA certified the current key? A certificate that the root signed itself doesn't count: it is from before the
# CA had an intermediate and started over, and the CA has no record of it.
CERTIFIED=
if have "$CERTS_SECRET"; then
  gc secrets versions access latest --secret "$CERTS_SECRET" > "$TMP/current.pem"
  "$OPENSSL" x509 -in "$TMP/current.pem" > "$TMP/current-leaf.pem"
  if is_for "$TMP/current.pem" "$TMP/key.der" &&
    ! "$OPENSSL" verify -no_check_time -purpose any -CAfile "$ROOT" "$TMP/current-leaf.pem" >/dev/null 2>&1; then
    CERTIFIED=1
  fi
fi

if [ -n "$CERTIFIED" ]; then
  if have "$NEXT_SECRET"; then
    gc secrets versions access latest --secret "$NEXT_SECRET" > "$TMP/next.pem"
    public "$TMP/next.pem" "$TMP/next.der"
  fi
  # None yet, or the last one has become the current key
  if [ ! -f "$TMP/next.der" ] || cmp -s "$TMP/next.der" "$TMP/key.der"; then
    # Node, not openssl: macOS's LibreSSL can't make Ed25519 keys
    node -e '
      const { generateKeyPairSync } = require("crypto")
      const pair = process.argv[1] === "p256" ? generateKeyPairSync("ec", { namedCurve: "P-256" }) : generateKeyPairSync("ed25519")
      process.stdout.write(pair.privateKey.export({ type: "pkcs8", format: "pem" }))' "$TYPE" > "$TMP/next.pem"
    public "$TMP/next.pem" "$TMP/next.der"
    put "$NEXT_SECRET" "$TMP/next.pem"
    echo "made a new key in the secret $NEXT_SECRET"
  fi
  if ! listed "$TMP/next.der" >/dev/null; then
    (umask 022
      python3 "$HERE/issuer_keys.py" add "$JWKS" "$TMP/key.der" "$KID" "$TMP/current.pem"
      python3 "$HERE/issuer_keys.py" add "$JWKS" "$TMP/next.der")
    cat >&2 <<STOP
No certificate yet: $DID doesn't list the new key, and the CA has already certified the current one.
  1. Commit pki/$NAME.jwks.json, which has both, and run $DEPLOY. It goes on signing with the current key.
  2. Wait an hour: others keep a DID document for a while, and wouldn't know the new key.
  3. Run this again.
STOP
    exit 1
  fi
  mv "$TMP/next.pem" "$TMP/new.pem"; mv "$TMP/next.der" "$TMP/new.der"
else
  cp "$TMP/key.pem" "$TMP/new.pem"; cp "$TMP/key.der" "$TMP/new.der"
fi

mkdir -p "$ISSUED"
find_chain() {
  local chain
  for chain in "$ISSUED"/*.chain.pem; do
    if [ -f "$chain" ] && is_for "$chain" "$TMP/new.der"; then echo "$chain"; return; fi
  done
}
CHAIN=$(find_chain)
if [ -n "$CHAIN" ]; then
  echo "going on with the certificate already issued for this key: $CHAIN"
else
  (cd "$CA_SRC" && cargo build -q --bin enroll-wallet)
  curl -fsS -X POST "$CA/api/invitations" -H 'content-type: application/json' -d '{}' |
    python3 -c 'import json,sys; sys.stdout.write(json.load(sys.stdin)["url"])' > "$TMP/invitation"
  "$CA_SRC/target/debug/enroll-wallet" enroll --invitation "$(cat "$TMP/invitation")" --agent "$DID" \
    --key "$TMP/new.pem" --key-type "$TYPE" --out "$ISSUED"
  CHAIN=$(find_chain)
  [ -n "$CHAIN" ] || { echo "the certificate in $ISSUED is for another key" >&2; exit 1; }
fi

# The chain is from our root. The CA issues from an intermediate, which is in the chain
"$OPENSSL" x509 -in "$CHAIN" > "$TMP/leaf.pem"
"$OPENSSL" verify -purpose any -CAfile "$ROOT" -untrusted "$CHAIN" "$TMP/leaf.pem"
"$OPENSSL" x509 -in "$TMP/leaf.pem" -noout -subject -serial -enddate

# The key first: if the certificate then fails to follow, running this again puts it right. A service that starts
# between the two has a key and a certificate that don't match, and may not start until both are there.
cmp -s "$TMP/new.der" "$TMP/key.der" || put "$KEY_SECRET" "$TMP/new.pem"
put "$CERTS_SECRET" "$CHAIN"
echo "now run $DEPLOY to publish it"
