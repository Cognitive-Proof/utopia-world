# Sourced by the deploy scripts of the services that sign C2PA manifests; they define gc().
#
# claim_secrets <service> puts pki/private/c2pa/<service>.key and pki/c2pa/<service>.chain.pem, the service's key and its
# certificate under the Utopia C2PA root, in the secrets <service>-claim-key and <service>-claim-chain.
# trust-list/tools/c2pa_ca.py makes both files, and renews the certificate for the same key; this then uploads the new
# chain. Validators trust it through Utopia's C2PA trust list.
#
# The secrets' names are new on purpose: the services mount `latest`, so a new version of the older test certificates'
# secrets would reach the running service without a deploy.
claim_secrets() {
  local pki key chain pub ssl
  # macOS's own can't read Ed25519 keys
  ssl="${OPENSSL:-$(brew --prefix openssl@3 2>/dev/null)/bin/openssl}"
  [ -x "$ssl" ] || ssl=openssl
  pki=$(cd "$(dirname "${BASH_SOURCE[0]}")/../pki" && pwd)
  key=$pki/private/c2pa/$1.key
  chain=$pki/c2pa/$1.chain.pem
  if gc secrets describe "$1-claim-key" >/dev/null 2>&1; then
    pub=$(gc secrets versions access latest --secret "$1-claim-key" | "$ssl" pkey -pubout) || return 1
  else
    pub=$("$ssl" pkey -in "$key" -pubout) || return 1
  fi
  [ "$("$ssl" x509 -in "$chain" -noout -pubkey)" = "$pub" ] || { echo "$chain is not for the key of $1" >&2; return 1; }
  "$ssl" x509 -in "$chain" -noout -checkend 2592000 >/dev/null ||
    echo "!! The C2PA certificate of $1 ends within 30 days: renew it with trust-list/tools/c2pa_ca.py" >&2
  gc secrets describe "$1-claim-key" >/dev/null 2>&1 ||
    gc secrets create "$1-claim-key" --replication-policy automatic --data-file "$key" || return 1
  if ! gc secrets describe "$1-claim-chain" >/dev/null 2>&1; then
    gc secrets create "$1-claim-chain" --replication-policy automatic --data-file "$chain" || return 1
  elif ! gc secrets versions access latest --secret "$1-claim-chain" | cmp -s - "$chain"; then
    gc secrets versions add "$1-claim-chain" --data-file "$chain" || return 1
  fi
}
