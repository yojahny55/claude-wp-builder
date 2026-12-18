#!/usr/bin/env bash
# A slow is-agentic scan outlives the 85 s stream request, so bin/geo-scan.sh --start gave up
# ("did not complete") on a scan that was still running and would have produced a report a
# minute later. It now polls the report endpoint with a growing pause for a documented total,
# and says how many polls it made when it gives up. A server `error` event is not polled.
# Tested by behavior with a fake curl and a fake sleep on PATH: is-agentic is never called.
set -euo pipefail
cd "$(dirname "$0")/../.."
fail() { echo "FAIL: $*"; exit 1; }

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fresh_ts=$(date -u +%Y-%m-%dT%H:%M:%SZ)
old_ts=$(date -u -d '2 days ago' +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v-2d +%Y-%m-%dT%H:%M:%SZ)
printf '{"score":82,"scanned_at":"%s","issues":[]}' "$fresh_ts" > "$tmp/fresh.json"
printf '{"score":80,"scanned_at":"%s","issues":[]}' "$old_ts" > "$tmp/old.json"

# The stream never completes (curl's --max-time cut it). Report fetches answer $FIRST until the
# Nth one, then $READY; $LOG counts them. STREAM_BODY is what the stream wrote before it ended.
cat > "$tmp/curl" <<'SHIM'
#!/usr/bin/env bash
o=""; a=("$@")
for ((i=0;i<${#a[@]};i++)); do [ "${a[i]}" = -o ] && o=${a[i+1]}; done
case "$*" in
  *scan/stream*) printf '%s' "${STREAM_BODY:-}" > "$o"; echo "curl: (28) Operation timed out" >&2; exit 28 ;;
  *) echo fetch >> "$LOG"; n=$(grep -c fetch "$LOG")
     if [ "$n" -ge "${READY_AT:-999}" ]; then cp -f "$READY" "$o"; printf 200
     elif [ -n "${FIRST:-}" ]; then cp -f "$FIRST" "$o"; printf 200
     else : > "$o"; printf 404; fi ;;
esac
SHIM
cat > "$tmp/sleep" <<'SHIM'
#!/usr/bin/env bash
echo "$1" >> "$SLEEPS"
SHIM
chmod +x "$tmp/curl" "$tmp/sleep"
run() { # args... ; env is set by the caller; sets out, err, status
  : > "$tmp/log"; : > "$tmp/sleeps"
  LOG="$tmp/log" SLEEPS="$tmp/sleeps" PATH="$tmp:$PATH" \
    bash bin/geo-scan.sh example.com --start "$@" >"$tmp/out" 2>"$tmp/err" && status=0 || status=$?
  out=$(cat "$tmp/out"); err=$(cat "$tmp/err")
}

# 1. No report, the stream is cut, the report shows up on the 4th fetch (the 1st is the
#    "does a report exist" check, then three polls): printed, exit 0, pauses grow 10, 20, 30.
READY="$tmp/fresh.json" READY_AT=4 run
[ "$status" -eq 0 ] || fail "a scan that finished after the stream was cut must exit 0 (got $status: $out)"
grep -q '"score":82' <<<"$out" || fail "the polled report must be printed"
[ "$(paste -sd, "$tmp/sleeps")" = "10,20,30" ] || fail "the pauses must grow 10,20,30 (got $(paste -sd, "$tmp/sleeps"))"
grep -q 'polling for the report' <<<"$err" || fail "the poll must be announced on stderr"

# 2. The report never appears: the total is respected and the message counts the polls.
READY="$tmp/fresh.json" READY_AT=999 run
[ "$status" -eq 2 ] || fail "no report after the poll must exit 2 (got $status)"
grep -q 'did not complete' <<<"$out" || fail "the give-up message must keep 'did not complete'"
grep -q 'after 9 poll(s) over 240 s' <<<"$out" || fail "the give-up message must count the polls (got: $out)"
total=$(paste -sd+ "$tmp/sleeps" | bc 2>/dev/null || awk '{s+=$1} END {print s}' "$tmp/sleeps")
[ "$total" = 240 ] || fail "the pauses must add up to the 240 s default (got $total)"

# 3. The budget is configurable, and 0 restores the old behaviour: no poll, no sleep.
GEO_SCAN_POLL_SECONDS=25 READY="$tmp/fresh.json" READY_AT=999 run
grep -q 'after 2 poll(s) over 25 s' <<<"$out" || fail "GEO_SCAN_POLL_SECONDS was not honoured (got: $out)"
GEO_SCAN_POLL_SECONDS=0 READY="$tmp/fresh.json" READY_AT=999 run
[ "$status" -eq 2 ] && [ ! -s "$tmp/sleeps" ] && ! grep -q 'poll(s)' <<<"$out" || fail "GEO_SCAN_POLL_SECONDS=0 must not poll"
GEO_SCAN_POLL_SECONDS=abc run
[ "$status" -eq 1 ] || fail "a non-numeric GEO_SCAN_POLL_SECONDS must be refused (got $status)"

# 4. The server said the scan failed: waiting would only make it slower.
STREAM_BODY=$'data: {"type": "error", "message": "unreachable"}\n' READY="$tmp/fresh.json" READY_AT=999 run
[ "$status" -eq 2 ] && [ ! -s "$tmp/sleeps" ] || fail "a server error event must not be polled"

# 5. A stale report being refreshed: polling accepts only a report whose scanned_at changed.
FIRST="$tmp/old.json" READY="$tmp/fresh.json" READY_AT=4 run
[ "$status" -eq 0 ] && grep -q '"score":82' <<<"$out" || fail "a stale report must be replaced by the polled fresh one (status $status)"
FIRST="$tmp/old.json" READY="$tmp/fresh.json" READY_AT=999 GEO_SCAN_POLL_SECONDS=20 run
[ "$status" -eq 4 ] && grep -q '"score":80' <<<"$out" && grep -q '^STALE:' <<<"$err" || fail "a stale report that never refreshed must stay exit 4 with the old report (status $status)"

# 6. The docs say what a caller must allow.
grep -Fq GEO_SCAN_POLL_SECONDS bin/geo-scan.sh && grep -Fq GEO_SCAN_POLL_SECONDS skills/wp-audit-geo-standards/SKILL.md || fail "the poll budget is not documented"
echo PASS
