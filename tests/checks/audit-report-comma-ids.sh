#!/usr/bin/env bash
# --accept / --unaccept / --mark-fixed split their value on every comma, so a finding whose
# resource holds one (a CSS selector list, a font stack) could not be named; the only way
# was the bare check id, which marks every entry of the check. Runs bin/audit-report.mjs on
# a temp ledger and pins that a comma inside an id wins over splitting, inside a list too,
# and that an unknown id still refuses without writing.
set -euo pipefail
. "$(dirname "$0")/../lib/assert.sh"
cd "$(dirname "$0")/../.." || exit 1
command -v node >/dev/null || { echo "SKIP: node missing"; echo PASS; exit 0; }
R="$PWD/bin/audit-report.mjs"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cd "$T"
cat > .wp-audit-findings.json <<'JSON'
{"ledger_version":1,"findings":[
{"check":"A11Y-010","resource":".nav a, .nav button","status":"still_failing","severity":"WARNING"},
{"check":"A11Y-010","resource":".card a","status":"still_failing","severity":"WARNING"},
{"check":"PERF-020","resource":"font-family: Inter, sans-serif","status":"new","severity":"INFO"},
{"check":"SEO-055","resource":"menu_item:88","status":"new","severity":"INFO"}]}
JSON
st() { node -e 'const l=JSON.parse(require("fs").readFileSync(".wp-audit-findings.json"));console.log(l.findings.filter(e=>e.check+(e.resource?":"+e.resource:"")==process.argv[1])[0].status)' "$1"; }
run() { node "$R" "$@" --out out; }

run --mark-fixed 'A11Y-010:.nav a, .nav button' --evidence x >/dev/null 2>"$T/err" || { cat "$T/err"; fail "an id with a comma was refused"; }
[ "$(st 'A11Y-010:.nav a, .nav button')" = fixed_unverified ] || fail "comma id not marked"
[ "$(st 'A11Y-010:.card a')" = still_failing ] || fail "comma id spilled onto another entry of the check"

run --mark-fixed 'A11Y-010:.card a,PERF-020:font-family: Inter, sans-serif,SEO-055' --evidence x >/dev/null 2>"$T/err" || { cat "$T/err"; fail "a list holding a comma id was refused"; }
[ "$(st 'A11Y-010:.card a')" = fixed_unverified ] && [ "$(st 'PERF-020:font-family: Inter, sans-serif')" = fixed_unverified ] \
  && [ "$(st SEO-055:menu_item:88)" = fixed_unverified ] || fail "list with a comma id not fully applied"

run --accept 'A11Y-010:.nav a, .nav button' --reason r >/dev/null 2>&1 || fail "--accept with a comma id refused"
[ "$(st 'A11Y-010:.nav a, .nav button')" = accepted ] || fail "--accept did not take the comma id"
run --unaccept 'A11Y-010:.nav a, .nav button' >/dev/null 2>&1 || fail "--unaccept with a comma id refused"

before=$(cat .wp-audit-findings.json)
msg=$(run --accept 'A11Y-010:.nav a, .nav buttom,SEO-055' --reason r 2>&1 >/dev/null) && fail "an unknown comma id was accepted"
[ "$before" = "$(cat .wp-audit-findings.json)" ] || fail "a refused --accept wrote the ledger"
printf '%s' "$msg" | grep >/dev/null -Fc '.card a' || fail "refusal does not name the ledger ids of that check"
echo PASS
