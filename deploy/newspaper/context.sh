#!/usr/bin/env bash
# Makes The Newspaper's build context in $1: the repos it builds against, each at its committed HEAD (git
# archive, so untracked and uncommitted files never go in), plus the Dockerfile. Prints the commits.
set -euo pipefail
OUT=$1
HERE=$(cd "$(dirname "$0")" && pwd)
GH=${GH:-$(cd "$HERE/../../.." && pwd)}
mkdir -p "$OUT"
pack() { # repo [paths...]
  local repo=$1; shift
  if [ -n "$(git -C "$GH/$repo" status --porcelain --untracked-files=no)" ]; then
    echo "$GH/$repo has uncommitted changes; commit them first" >&2; exit 1
  fi
  mkdir -p "$OUT/$repo"
  git -C "$GH/$repo" archive HEAD "$@" | tar -x -C "$OUT/$repo"
  echo "$repo=$(git -C "$GH/$repo" rev-parse --short=12 HEAD)"
}
pack utopia-newspaper
pack c2pa-signing-service-rust
pack consent-a-tron
# Only the two crates the Newspaper uses, and the workspace around them
pack did-com-o-tron Cargo.toml Cargo.lock server/crates/didcomm_agent server/crates/signer
cp "$HERE/Dockerfile" "$OUT/Dockerfile"
