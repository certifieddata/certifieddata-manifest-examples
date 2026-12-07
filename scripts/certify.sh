#!/usr/bin/env bash
# Certify one UTF-8 text file through POST {api-url}/api/notary/certify.
# Used by action.yml; also runnable by hand:
#   CD_FILE=manifest.json ./scripts/certify.sh
#
# Env: CD_FILE (required), CD_API_KEY, CD_API_URL, CD_FILENAME, CD_FAIL_ON_PAYWALL
# Outputs (GITHUB_OUTPUT when set): certificate-id, verify-url, artifact-hash, status
set -uo pipefail

MAX_BYTES=5000000
UPGRADE_URL="https://certifieddata.io/pricing"
API_URL="${CD_API_URL:-https://certifieddata.io}"
API_URL="${API_URL%/}"
OUT="${GITHUB_OUTPUT:-/dev/null}"
TMP="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
FAIL_ON_PAYWALL="$(printf '%s' "${CD_FAIL_ON_PAYWALL:-true}" | tr '[:upper:]' '[:lower:]')"

emit() { printf '%s=%s\n' "$1" "$2" >> "$OUT"; }
fail() {
  echo "::error title=CertifiedData::$1"
  emit status error
  exit 1
}

emit certificate-id ""
emit verify-url ""
emit artifact-hash ""

for tool in curl jq iconv; do
  command -v "$tool" >/dev/null 2>&1 || fail "'$tool' is required on the runner but was not found."
done

FILE="${CD_FILE:-}"
[ -n "$FILE" ] || fail "Input 'file' is required."
[ -f "$FILE" ] || fail "File not found: $FILE"
[ -r "$FILE" ] || fail "File is not readable: $FILE"

BYTES=$(wc -c < "$FILE" | tr -d ' ')
[ "$BYTES" -gt 0 ] || fail "File is empty: $FILE"
[ "$BYTES" -le "$MAX_BYTES" ] || fail "File is $BYTES bytes; the notary limit is 5 MB ($MAX_BYTES bytes). Certify a manifest or a smaller file instead."
iconv -f UTF-8 -t UTF-8 "$FILE" >/dev/null 2>&1 || fail "File is not valid UTF-8 text. The notary endpoint accepts UTF-8 text only; certify a JSON or text manifest that references your binary by hash."

case "$API_URL" in
  https://*|http://127.0.0.1*|http://localhost*) ;;
  *) fail "api-url must start with https:// (got '$API_URL')." ;;
esac

NAME="${CD_FILENAME:-$(basename "$FILE")}"
BODY="$TMP/certifieddata-request.$$.json"
RESP="$TMP/certifieddata-response.$$.json"
JAR="$TMP/certifieddata-session.txt"
CFG="$TMP/certifieddata-curl.$$.cfg"
trap 'rm -f "$BODY" "$RESP" "$CFG"' EXIT

jq -n --rawfile content "$FILE" --arg filename "$NAME" \
  '{content: $content, type: "text", filename: $filename, mime_type: "text/plain"}' > "$BODY" \
  || fail "Could not build the request body."

# Auth header goes through a private config file so the key never appears in the process list.
umask 077
: > "$CFG"
if [ -n "${CD_API_KEY:-}" ]; then
  echo "::add-mask::$CD_API_KEY"
  printf 'header = "Authorization: Bearer %s"\n' "$CD_API_KEY" >> "$CFG"
fi

# Retry only when the connection could not be made (curl exit 6/7), never after the
# request may have reached the server, so a retry cannot issue a second certificate.
HTTP=""
for attempt in 1 2 3; do
  HTTP=$(curl -sS -o "$RESP" -w '%{http_code}' --max-time 60 --connect-timeout 15 \
    -X POST "$API_URL/api/notary/certify" \
    -H 'Content-Type: application/json' \
    -H 'Accept: application/json' \
    -H 'User-Agent: certifieddata-manifest-examples-action/1' \
    -b "$JAR" -c "$JAR" \
    -K "$CFG" --data-binary "@$BODY" 2>"$TMP/certifieddata-curl.err")
  RC=$?
  if [ "$RC" -eq 0 ]; then break; fi
  if [ "$RC" -eq 6 ] || [ "$RC" -eq 7 ]; then
    [ "$attempt" -lt 3 ] && { sleep $((attempt * 2)); continue; }
  fi
  fail "Network error calling $API_URL (curl exit $RC): $(tr '\n' ' ' < "$TMP/certifieddata-curl.err")"
done

ERR_CODE=$(jq -r '.error // empty' "$RESP" 2>/dev/null || true)
ERR_MSG=$(jq -r '.message // empty' "$RESP" 2>/dev/null || true)

case "$HTTP" in
  200)
    CERT_ID=$(jq -r '.cert_id // empty' "$RESP" 2>/dev/null || true)
    VERIFY_URL=$(jq -r '.verify_url // empty' "$RESP" 2>/dev/null || true)
    HASH=$(jq -r '.artifact_hash // empty' "$RESP" 2>/dev/null || true)
    [ -n "$CERT_ID" ] && [ -n "$VERIFY_URL" ] || fail "Unexpected 200 response without cert_id/verify_url."
    emit certificate-id "$CERT_ID"
    emit verify-url "$VERIFY_URL"
    emit artifact-hash "$HASH"
    emit status certified
    echo "Certified $NAME"
    echo "  certificate-id: $CERT_ID"
    echo "  verify-url:     $VERIFY_URL"
    if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
      {
        echo "### CertifiedData certificate issued"
        echo ""
        echo "- File: \`$NAME\`"
        echo "- Certificate ID: \`$CERT_ID\`"
        echo "- Artifact hash: \`$HASH\`"
        echo "- Verify: $VERIFY_URL"
      } >> "$GITHUB_STEP_SUMMARY"
    fi
    ;;
  402)
    emit status paywall
    MSG="CertifiedData free notarizations are used up. Add credit ($UPGRADE_URL): \$5 per notarization or 5 for \$15."
    if [ "$FAIL_ON_PAYWALL" = "false" ]; then
      echo "::warning title=CertifiedData paywall::$MSG No certificate was issued."
      exit 0
    fi
    echo "::error title=CertifiedData paywall::$MSG"
    exit 1
    ;;
  413) fail "The service rejected the file as too large (HTTP 413). The notary limit is 5 MB." ;;
  400) fail "The service rejected the request (HTTP 400${ERR_CODE:+, $ERR_CODE}): ${ERR_MSG:-bad request}" ;;
  429) fail "Rate limited by the service (HTTP 429). Retry later." ;;
  5??) fail "CertifiedData service error (HTTP $HTTP${ERR_CODE:+, $ERR_CODE}): ${ERR_MSG:-try again shortly}. No certificate was issued." ;;
  *)   fail "Unexpected response (HTTP $HTTP${ERR_CODE:+, $ERR_CODE}): ${ERR_MSG:-no message}" ;;
esac
