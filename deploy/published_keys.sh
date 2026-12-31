# Sourced by the deploy scripts of the services that certify.sh certifies.
#
# published_keys <name> <key secret>: the env file's line with every public key in pki/<name>.jwks.json, for the service's
# DID document. Nothing while the service has only had one key: it then lists the key it signs with.
published_keys() {
  local file
  file=$(cd "$(dirname "${BASH_SOURCE[0]}")/../pki" && pwd)/$1.jwks.json
  if [ -f "$file" ]; then
    python3 -c 'import json,sys; print("PUBLISHED_KEYS: \x27" + json.dumps(json.load(open(sys.argv[1])), separators=(",", ":")) + "\x27")' "$file"
  elif gc secrets describe "$2-next" >/dev/null 2>&1; then
    echo "$file is missing, but $1 has had more than one key: without it the old ones would no longer be published" >&2
    return 1
  fi
}
