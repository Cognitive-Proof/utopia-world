#!/usr/bin/env bash
# Makes the Consent Registry's build context in $1: the repos it builds against, each at its committed HEAD (git
# archive, so untracked and uncommitted files never go in), plus the Dockerfile. Prints the commits.
set -euo pipefail
OUT=$1
HERE=$(cd "$(dirname "$0")" && pwd)
GH=$(cd "$HERE/../../.." && pwd)
mkdir -p "$OUT"
for repo in utopia-consent consent-a-tron Open_Wallet_Tauri; do
  if [ -n "$(git -C "$GH/$repo" status --porcelain --untracked-files=no)" ]; then
    echo "$GH/$repo has uncommitted changes; commit them first" >&2; exit 1
  fi
  mkdir -p "$OUT/$repo"
  git -C "$GH/$repo" archive HEAD | tar -x -C "$OUT/$repo"
  echo "$repo=$(git -C "$GH/$repo" rev-parse --short=12 HEAD)"
done
cp "$HERE/Dockerfile" "$OUT/Dockerfile"
