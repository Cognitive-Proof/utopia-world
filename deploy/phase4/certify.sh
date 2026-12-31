#!/usr/bin/env bash
# Gets the Utopia CA certificate for a Phase 4 issuer's key: ../certify.sh, which explains how, for these two.
#
#   deploy/phase4/certify.sh citizens|hospital
set -euo pipefail
NAME=${1:?usage: certify.sh citizens|hospital}
case "$NAME" in citizens|hospital) ;; *) echo "no issuer $NAME" >&2; exit 1 ;; esac
exec "$(dirname "$0")/../certify.sh" "$NAME"
