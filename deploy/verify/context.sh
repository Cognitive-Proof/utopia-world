#!/usr/bin/env bash
# Makes the build context of verify.utopia-world.dev in $1: the repositories it is built from, each at its committed HEAD (git
# archive, so untracked and uncommitted files never go in). Prints the commits.
#   $2: the credential-verifying-service checkout. Its `presentations` branch knows the Citizen Card; its `main` doesn't.
set -euo pipefail
OUT=$1
HERE=$(cd "$(dirname "$0")" && pwd)
GH=$(cd "$HERE/../../.." && pwd)
CHECKS=${2:-$GH/credential-verifying-service-v2}
grep -q 'CitizenCard/v1' <(git -C "$CHECKS" show HEAD:config/verifier.utopia.yaml) ||
  { echo "$CHECKS doesn't check Citizen Cards: signing in with Utopia ID would stop working" >&2; exit 1; }
add() { # checkout, name in the context
  if [ -n "$(git -C "$1" status --porcelain --untracked-files=no)" ]; then
    echo "$1 has uncommitted changes; commit them first" >&2; exit 1
  fi
  mkdir -p "$OUT/$2"
  git -C "$1" archive HEAD | tar -x -C "$OUT/$2"
  echo "$2=$(git -C "$1" rev-parse --short=12 HEAD) ($(git -C "$1" branch --show-current))"
}
add "$CHECKS" credential-verifying-service
for repo in utopia-verifier utopia-delegate c2pa-react-component c2pa-react-cawg-component; do add "$GH/$repo" "$repo"; done
# Not in the image, and large
rm -rf "$OUT/utopia-verifier/examples" "$OUT/utopia-verifier/wasm"
cp "$HERE/Dockerfile" "$HERE/front.mjs" "$OUT/"
