#!/usr/bin/env bash
# Certify a text file (for example a manifest) from your terminal.
#
# Usage:
#   ./scripts/submit.sh examples/single-dataset.json
#
# Optional: CERTIFIEDDATA_API_KEY, CERTIFIEDDATA_BASE_URL (testing only).
set -euo pipefail
[ -n "${1:-}" ] || { echo "usage: submit.sh <file>" >&2; exit 2; }
CD_FILE="$1" CD_API_KEY="${CERTIFIEDDATA_API_KEY:-}" CD_API_URL="${CERTIFIEDDATA_BASE_URL:-https://certifieddata.io}" \
  exec bash "$(dirname "$0")/certify.sh"
