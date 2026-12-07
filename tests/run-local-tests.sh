#!/usr/bin/env bash
# Offline tests for scripts/certify.sh against tests/mock_server.py. Uses no real quota.
set -uo pipefail
cd "$(dirname "$0")/.."
PORT="${PORT:-8787}"
W="$(mktemp -d)"
export MOCK_LOG="$W/last.json" RUNNER_TEMP="$W" CD_RETRY_SLEEP=0
python3 tests/mock_server.py "$PORT" & SRV=$!
trap 'kill $SRV 2>/dev/null; rm -rf "$W"' EXIT
for i in $(seq 1 30); do curl -s -o /dev/null "http://127.0.0.1:$PORT/" && break; sleep 0.2; done

pass=0; failn=0
check() { if [ "$2" = "$3" ]; then pass=$((pass+1)); echo "ok   - $1"; else failn=$((failn+1)); echo "FAIL - $1 (expected '$3', got '$2')"; fi; }
run() { # name, file, extra env...  -> sets RC, OUTF
  local f="$1"; shift
  OUTF="$W/out.$RANDOM"; : > "$OUTF"
  env GITHUB_OUTPUT="$OUTF" CD_FILE="$f" CD_API_URL="http://127.0.0.1:$PORT" "$@" bash scripts/certify.sh > "$W/stdout" 2>&1; RC=$?
}
getout() { grep "^$1=" "$OUTF" | tail -1 | cut -d= -f2-; }

echo '{"hello":"world"}' > "$W/ok.json"
run "$W/ok.json" CD_API_KEY=secret123
check "200: exit 0" "$RC" 0
check "200: status" "$(getout status)" certified
check "200: certificate-id is uuid" "$(getout certificate-id | grep -cE '^[0-9a-f-]{36}$')" 1
check "200: verify-url" "$(getout verify-url | grep -c '^https://certifieddata.io/verify/')" 1
check "200: hash output" "$(getout artifact-hash | grep -c '^sha256:')" 1
check "request: path" "$(jq -r .path "$MOCK_LOG")" /api/notary/certify
check "request: bearer header" "$(jq -r .authorization "$MOCK_LOG")" "Bearer secret123"
check "request: content round-trip" "$(jq -r .body.content "$MOCK_LOG")" '{"hello":"world"}'
check "request: filename" "$(jq -r .body.filename "$MOCK_LOG")" ok.json
check "api key is masked in logs" "$(grep -c '::add-mask::secret123' "$W/stdout")" 1

run "$W/ok.json"
check "no key: no Authorization header" "$(jq -r .authorization "$MOCK_LOG")" null

echo PAYWALL > "$W/pay.txt"
run "$W/pay.txt"
check "402 default: fails" "$RC" 1
check "402 default: status" "$(getout status)" paywall
check "402 default: upgrade link" "$(grep -c 'certifieddata.io/pricing' "$W/stdout")" 1
run "$W/pay.txt" CD_FAIL_ON_PAYWALL=false
check "402 fail-on-paywall=false: exit 0" "$RC" 0
check "402 fail-on-paywall=false: warning" "$(grep -c '^::warning' "$W/stdout")" 1
check "402 fail-on-paywall=false: no cert id" "$(getout certificate-id)" ""

echo SERVER_ERROR > "$W/e.txt"; run "$W/e.txt"
check "500: fails" "$RC" 1
check "500: status" "$(getout status)" error
echo BAD > "$W/b.txt"; run "$W/b.txt"
check "400: fails" "$RC" 1
echo TOO_LARGE > "$W/t.txt"; run "$W/t.txt"
check "413 from server: fails" "$RC" 1

head -c 5000001 /dev/zero | tr '\0' 'a' > "$W/big.txt"; rm -f "$MOCK_LOG"; run "$W/big.txt"
check "oversized: fails" "$RC" 1
check "oversized: no request sent" "$([ -e "$MOCK_LOG" ] && echo sent || echo none)" none
head -c 5000000 /dev/zero | tr '\0' 'a' > "$W/max.txt"; run "$W/max.txt"
check "exactly 5,000,000 bytes: accepted" "$RC" 0

printf '\xff\xfe\x00bad' > "$W/bin.dat"; rm -f "$MOCK_LOG"; run "$W/bin.dat"
check "non-UTF-8: fails" "$RC" 1
check "non-UTF-8: no request sent" "$([ -e "$MOCK_LOG" ] && echo sent || echo none)" none
: > "$W/empty.txt"; run "$W/empty.txt"
check "empty file: fails" "$RC" 1
run "$W/nope.txt"
check "missing file: fails" "$RC" 1
printf 'héllo — ✓ 日本語\n' > "$W/u.txt"; run "$W/u.txt"
check "UTF-8 multibyte: accepted" "$RC" 0
check "UTF-8 multibyte: round-trip" "$(jq -r .body.content "$MOCK_LOG")" "$(cat "$W/u.txt")"
run "$W/ok.json" CD_API_URL="http://127.0.0.1:1"
check "network error: fails" "$RC" 1
check "network error: status" "$(getout status)" error
run "$W/ok.json" CD_API_URL="http://example.com"
check "non-https api-url rejected" "$RC" 1

run "$W/ok.json" CD_API_KEY=badkey
check "401: fails" "$RC" 1
check "401: mentions key secret" "$(grep -c 'CERTIFIEDDATA_API_KEY' "$W/stdout")" 1
echo ANONPAY > "$W/ap.txt"; run "$W/ap.txt"
check "402 anonymous: fails" "$RC" 1
check "402 anonymous: explains api-key" "$(grep -c 'secrets.CERTIFIEDDATA_API_KEY' "$W/stdout")" 1
echo UNVERIFIED > "$W/uv.txt"; run "$W/uv.txt"
check "403 unverified: fails" "$RC" 1
check "403 unverified: says verify email" "$(grep -c 'Verify your CertifiedData account email' "$W/stdout")" 1
echo INPROGRESS > "$W/ip.txt"; run "$W/ip.txt"
check "409: retried then fails" "$RC" 1
echo RATE > "$W/r.txt"; run "$W/r.txt"
check "429: fails" "$RC" 1
check "429: shows retry" "$(grep -c 'retry in 42s' "$W/stdout")" 1
run "$W/ok.json" GITHUB_REPOSITORY=acme/widgets
check "repo header sent" "$(jq -r .repo "$MOCK_LOG")" acme/widgets

echo; echo "passed=$pass failed=$failn"
[ "$failn" -eq 0 ]
