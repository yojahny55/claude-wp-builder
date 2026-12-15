#!/usr/bin/env bash
# A render with --run/--agents never wrote the ledger, so Step 7.5 had the model move every
# entry by hand. --reconcile applies ledger.md's rules: new, still_failing (first_seen kept),
# resolved only where the run measured that check on that resource, fixed_unverified cleared
# when it fails again, accepted never moved, also_affects found, and no write without the flag.
set -euo pipefail
. "$(dirname "$0")/../lib/assert.sh"
cd "$(dirname "$0")/../.." || exit 1
grep -Fq -- '--reconcile' skills/wp-audit-run/references/ledger.md || fail "ledger.md does not document --reconcile"
grep -Fq -- '--reconcile' commands/wp-audit.md || fail "wp-audit.md does not call --reconcile"
command -v node >/dev/null || { echo "PASS (SKIP: no node)"; exit 0; }
root=$PWD tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
cat >ledger.json <<'JSON'
{"ledger_version":1,"findings":[
{"check":"A11Y-028","resource":"btn:1","status":"still_failing","severity":"WARNING","first_seen":"2026-01-01T00:00:00Z"},
{"check":"A11Y-028","resource":"btn:2","status":"still_failing","severity":"WARNING","first_seen":"2026-01-01T00:00:00Z"},
{"check":"SEC-036","resource":"wp_options.siteurl","status":"fixed_unverified","severity":"CRITICAL","fixed_at":"x","fix_evidence":"y","first_seen":"2026-01-02T00:00:00Z"},
{"check":"SEC-040","resource":"wp-config.php","status":"fixed_unverified","severity":"WARNING","fixed_at":"x","fix_evidence":"y"},
{"check":"SEO-001","status":"accepted","severity":"INFO","accepted_reason":"r"},
{"check":"PERF-005","resource":"img:1","status":"still_failing","severity":"INFO"},
{"check":"PERF-006","resource":"css:1","status":"new","severity":"INFO"},
{"check":"WP-001","resource":"old","status":"still_failing","severity":"INFO"}]}
JSON
cat >run.json <<'JSON'
{"site":"demo","date":"2026-10-02","categories":["a11y","security","performance"],"checks_executed":["A11Y-028","SEC-036","SEC-040","SEO-001","PERF-005","PERF-006"],
"findings":[
{"check":"A11Y-028","resource":"btn:1","severity":"WARNING","ownership":"code","category":"a11y","message":"small","root_cause":"small targets",
 "also_affects":[{"check":"A11Y-028","resource":"btn:9"}]},
{"check":"SEC-036","resource":"wp_options.siteurl","severity":"CRITICAL","ownership":"setting","category":"security","message":"dev host"},
{"check":"SEO-001","severity":"INFO","ownership":"content","category":"seo","message":"desc"},
{"check":"PERF-006","resource":"css:1","severity":"INFO","ownership":"code","category":"performance","message":"css"}]}
JSON
R=$root/bin/audit-report.mjs
before=$(cat ledger.json)
node "$R" --run run.json --out out --ledger ledger.json >/dev/null
[ "$before" = "$(cat ledger.json)" ] || fail "a render without --reconcile wrote the ledger"
cp ledger.json ledger0.json
node "$R" --run run.json --out out2 --ledger ledger.json --reconcile >log.txt || fail "--reconcile exited non-zero"
cmp -s out/informe-2026-10-02.md out2/informe-2026-10-02.md || fail "--reconcile changed the report the renderer wrote"
st() { node -e 'const l=JSON.parse(require("fs").readFileSync("ledger.json"));const e=l.findings.find(e=>e.check+(e.resource?":"+e.resource:"")==process.argv[1]);console.log(e?e.status+(e.fixed_at?"+fixed":""):"absent")' "$1"; }
[ "$(st A11Y-028:btn:1)" = still_failing ] || fail "found entry not still_failing"
[ "$(st A11Y-028:btn:2)" = resolved ] || fail "measured and absent entry not resolved"
[ "$(st A11Y-028:btn:9)" = new ] || fail "an also_affects entry was not added as found"
[ "$(st SEC-036:wp_options.siteurl)" = still_failing ] || fail "fixed_unverified that failed again: $(st SEC-036:wp_options.siteurl)"
[ "$(st SEC-040:wp-config.php)" = resolved+fixed ] || fail "fixed_unverified that was measured clean not resolved"
[ "$(st SEO-001)" = accepted ] || fail "an accepted entry moved"
[ "$(st PERF-005:img:1)" = resolved ] || fail "PERF-005 measured and absent not resolved"
[ "$(st PERF-006:css:1)" = still_failing ] || fail "new entry found again not still_failing"
[ "$(st WP-001:old)" = still_failing ] || fail "an entry whose check did not run was moved"
grep -q '"resolved_at"' ledger.json || fail "resolved entries carry no resolved_at"
grep -q '"first_seen": "2026-01-02T00:00:00Z"' ledger.json || fail "first_seen was not kept"
grep -Fq 'reconcile total' log.txt || fail "no total line"
grep -Fq 'resolved A11Y-028:btn:2' log.txt || fail "no line per transition"
# no checks_executed: nothing proves a check ran, so nothing may resolve
node -e 'const r=JSON.parse(require("fs").readFileSync("run.json"));delete r.checks_executed;require("fs").writeFileSync("run-bare.json",JSON.stringify(r))'
node "$R" --run run-bare.json --out out4 --ledger ledger0.json --reconcile >log4.txt || fail "bare run failed"
grep -q '"status": "resolved"' ledger0.json && fail "a run without checks_executed resolved an entry"
grep -Fq 'not measured' log4.txt || fail "unmeasured entries were not printed"
node "$R" --run run.json --out out3 --ledger fresh.json --reconcile >/dev/null || fail "missing ledger not handled"
[ "$(node -e 'console.log(JSON.parse(require("fs").readFileSync("fresh.json")).findings.length)')" = 5 ] || fail "new ledger not filled with the found entries"
node "$R" --accept X-1 --reason r --reconcile >/dev/null 2>&1 && fail "--reconcile accepted without a render"
# A folded finding keeps its own evidence and severity; its ledger entry used to get evidence: null.
cat >run-fold.json <<'JSON'
{"site":"demo","date":"2026-10-03","checks_executed":["WP-022","WP-063"],"findings":[
{"check":"WP-063","resource":"b.php","severity":"INFO","ownership":"code","category":"wp","message":"m","evidence":"grep b","root_cause":"globals"},
{"check":"WP-022","resource":"a.php","severity":"WARNING","ownership":"code","category":"wp","message":"m","evidence":"grep a","root_cause":"globals"},
{"check":"WP-063","resource":"c.php","severity":"INFO","ownership":"code","category":"wp","message":"m","evidence":"grep c","root_cause":"globals"}]}
JSON
node "$R" --run run-fold.json --out out5 --ledger fold.json --reconcile >/dev/null || fail "fold run failed"
got=$(node -e 'console.log(JSON.parse(require("fs").readFileSync("fold.json")).findings.map(e=>[e.check,e.resource,e.severity,e.evidence].join()).sort().join("|"))')
[ "$got" = "WP-022,a.php,WARNING,grep a|WP-063,b.php,INFO,grep b|WP-063,c.php,INFO,grep c" ] || fail "folded findings lost evidence or severity: $got"
# An old counted entry with no population: a count that still fails closes nothing, a clean one does.
count_run() { printf '{"site":"demo","date":"2026-10-04","checks_executed":["SEO-031"],"findings":[],"measurements":[{"check":"SEO-031","population":"theme-images","total":9,"measured":9,"failing":%s}]}' "$1" >run-count.json
  echo '{"ledger_version":1,"findings":[{"check":"SEO-031","resource":"media library","status":"new","severity":"WARNING"}]}' >count.json
  node "$R" --run run-count.json --out "out6-$1" --ledger count.json --reconcile >/dev/null || fail "count run failed"
  node -e 'console.log(JSON.parse(require("fs").readFileSync("count.json")).findings[0].status)'; }
[ "$(count_run 3)" = new ] || fail "a failing count over an unknown set closed an entry with no population"
[ "$(count_run 0)" = resolved ] || fail "a complete clean count did not close an entry with no population"
# Accepted in the ledger under one resource, in the previous report under another: not resolved.
prev='{"site":"demo","date":"2026-10-05","categories":["a11y"],"checks_executed":["A11Y-003"],"findings":[{"check":"A11Y-003","resource":"public pages","severity":"WARNING","ownership":"code","category":"a11y","message":"contrast"}]}'
echo "$prev" >p1.json
echo '{"site":"demo","date":"2026-10-06","categories":["a11y"],"checks_executed":["A11Y-003"],"findings":[]}' >p2.json
echo '{"ledger_version":1,"findings":[{"check":"A11Y-003","resource":"--green","status":"accepted","severity":"WARNING","accepted_reason":"brand"}]}' >acc.json
echo '{"ledger_version":1,"findings":[]}' >none.json
for l in acc none; do node "$R" --run p1.json --out "out7-$l" --ledger $l.json >/dev/null; node "$R" --run p2.json --out "out7-$l" --ledger $l.json >/dev/null; done
grep -Fq '**Resolved since the previous run:** 0' out7-acc/informe-2026-10-06.md || fail "a finding whose check is accepted was reported resolved"
grep -Fq 'Not counted as resolved' out7-acc/informe-2026-10-06.md || fail "the finding left out of resolved is not listed"
grep -Fq 'Not counted as resolved' out7-acc/informe-2026-10-06.html || fail "the HTML does not list it"
[ "$(grep -c "decidedCheck: 'No se cuentan" "$R")" = 1 ] || fail "the Spanish report has no text for it"
grep -Fq '**Resolved since the previous run:** 1' out7-none/informe-2026-10-06.md || fail "a fixed finding with no accepted entry is not resolved"
echo PASS
