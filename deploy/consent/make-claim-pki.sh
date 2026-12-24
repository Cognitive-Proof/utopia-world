#!/usr/bin/env bash
# Makes, in pki/private/consent (ignored by git), what the Consent Registry signs with, if missing:
#   claim-root.pem, claim.key, claim-chain.pem   a *test* C2PA root and the claim signer under it. The Utopia CA doesn't
#                                                issue C2PA claim-signing certificates. The root's key is thrown away.
#   issuer.key                                   the registry's own Ed25519 key, which the Utopia CA certifies (certify.sh)
set -euo pipefail
DIR=$(cd "$(dirname "$0")/../.." && pwd)/pki/private/consent
OPENSSL="${OPENSSL:-$(brew --prefix openssl@3 2>/dev/null)/bin/openssl}"
[ -x "$OPENSSL" ] || OPENSSL=openssl
"$OPENSSL" version | grep -q '^OpenSSL [3-9]' || { echo "OpenSSL 3 or later is required" >&2; exit 1; }
umask 077
mkdir -p "$DIR"
[ -f "$DIR/issuer.key" ] || "$OPENSSL" genpkey -algorithm ED25519 -out "$DIR/issuer.key"
[ -f "$DIR/claim-chain.pem" ] && exit 0
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
cd "$TMP"
ec() { "$OPENSSL" genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$1"; }
ec root.key
"$OPENSSL" req -new -x509 -key root.key -out root.pem -days 3650 \
  -subj "/C=XX/O=Utopia World/OU=Test: not for production trust/CN=Utopia Consent Registry C2PA Test Root" \
  -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign" -addext "subjectKeyIdentifier=hash"
ec claim.key
"$OPENSSL" req -new -key claim.key -out claim.csr -subj "/C=XX/O=Utopia World/OU=Test: not for production trust/CN=Utopia Consent Registry"
cat > ext <<EOF
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature
extendedKeyUsage=1.3.6.1.5.5.7.3.36
subjectKeyIdentifier=hash
authorityKeyIdentifier=keyid
EOF
"$OPENSSL" x509 -req -in claim.csr -CA root.pem -CAkey root.key -set_serial "0x$("$OPENSSL" rand -hex 16)" -days 825 -extfile ext -out claim.pem
cat claim.pem root.pem > claim-chain.pem
mv root.pem "$DIR/claim-root.pem"; mv claim.key "$DIR/claim.key"; mv claim-chain.pem "$DIR/claim-chain.pem"
echo "wrote $DIR"
