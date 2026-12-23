#!/usr/bin/env bash
# One page had two names. The browser suite filed `page:home` and `page:shop/x/` (the page's
# label) while the agents file `page:/` and `page:/shop/x/`, as aggregate.md says, so on a real
# audit --reconcile closed a defect under one name and opened it as new under the other. A
# site-level criterion was filed as `page:8 paginas`, an id that changes when one page is fixed.
# And with --agents plus --merge, the documented command, the suite's copy and the agent's copy
# of one defect were both printed: the merge ran before the agents' reports were read.
set -euo pipefail
. "$(dirname "$0")/../lib/assert.sh"
cd "$(dirname "$0")/../.." || exit 1
require_tool node
root=$PWD tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
R=$root/bin/audit-report.mjs

# --- the bridge files a page by its path and a site-level criterion as `site` ---
cp -R templates/audit-suite/. "$tmp/suite"
mkdir -p "$tmp/suite/results/audit"
cat >"$tmp/cfg.mjs" <<'JS'
import fs from 'fs';
const file = process.argv[2];
const src = fs.readFileSync(file, 'utf8');
fs.writeFileSync(file, `${src}\nmodule.exports.pages = [{ path: '/', name: 'home' }, { path: '/shop/x/', name: 'shop/x/' }, { path: '/home/', name: 'home/' }];\n`);
JS
node "$tmp/cfg.mjs" "$tmp/suite/audit.config.js"
row() { printf '{"c":"%s","name":"n","status":"fail","evidence":"e","rec":"r"}' "$1"; }
echo "{\"page\":\"home\",\"results\":[$(row 6),$(row 55)]}" >"$tmp/suite/results/audit/a.json"
echo "{\"page\":\"shop/x/\",\"results\":[$(row 6),$(row 55),$(row 38)]}" >"$tmp/suite/results/audit/b.json"
echo "{\"page\":\"home/\",\"results\":[$(row 6)]}" >"$tmp/suite/results/audit/c.json"
echo "{\"page\":\"_sitio-g2\",\"results\":[$(row 52)]}" >"$tmp/suite/results/audit/d.json"
(cd "$tmp/suite" && node scripts/to-run.js --out results/run.json >/dev/null) || fail "to-run.js failed"
got=$(node -e 'console.log(require(process.argv[1]).findings.map(f=>f.check+"="+f.resource).sort().join(" "))' "$tmp/suite/results/run.json")
want='UX-006=page:/ UX-006=page:/home/ UX-006=page:/shop/x/ UX-038=site UX-052=site UX-055=site'
[ "$got" = "$want" ] || fail "the suite's resources are: $got"

# --- an older ledger, with the suite's names, still matches ---
cd "$tmp"
mkdir agents
cat >ledger.json <<'JSON'
{"ledger_version":1,"findings":[
{"check":"UX-006","resource":"page:home","status":"still_failing","severity":"WARNING","first_seen":"2026-10-01T00:00:00Z"},
{"check":"UX-006","resource":"page:shop/x/","status":"still_failing","severity":"WARNING","first_seen":"2026-10-01T00:00:00Z"},
{"check":"UX-006","resource":"page:home/","status":"still_failing","severity":"WARNING","first_seen":"2026-10-01T00:00:00Z"},
{"check":"UX-009","resource":"page:shop/x/","status":"accepted","severity":"WARNING","accepted_reason":"decided"},
{"check":"UX-009","resource":"page:/shop/x/","status":"still_failing","severity":"WARNING","first_seen":"2026-10-01T00:00:00Z"},
{"check":"UX-009","resource":"page:shop/x","status":"resolved","severity":"WARNING","first_seen":"2026-10-01T00:00:00Z"},
{"check":"UX-014","resource":"page:shop/x/","status":"still_failing","severity":"WARNING","first_seen":"2026-10-01T00:00:00Z"},
{"check":"UX-014","resource":"page:/shop/x/","status":"still_failing","severity":"WARNING","first_seen":"2026-10-01T00:00:00Z"},
{"check":"UX-014","resource":"page:shop/x","status":"resolved","severity":"WARNING","first_seen":"2026-10-01T00:00:00Z"},
{"check":"UX-038","resource":"page:8 paginas","status":"still_failing","severity":"WARNING","first_seen":"2026-10-01T00:00:00Z"},
{"check":"UX-055","resource":"page:shop/x/","status":"still_failing","severity":"WARNING","first_seen":"2026-10-01T00:00:00Z"},
{"check":"UX-052","resource":"page:_sitio-g2","status":"still_failing","severity":"WARNING","first_seen":"2026-10-01T00:00:00Z"},
{"check":"SEO-031","resource":"page:shop/x/","status":"still_failing","severity":"INFO","first_seen":"2026-10-01T00:00:00Z"}]}
JSON
f() { printf '{"check":"%s","resource":"%s","severity":"WARNING","ownership":"code","message":"%s"%s}' "$1" "$2" "$3" "${4:-}"; }
cat >agents/wp-audit-ux.json <<JSON
{"category":"usability","checks_executed":["UX-006","UX-009","UX-014","UX-038"],"findings":[
$(f UX-006 page:/ m),$(f UX-006 page:/shop/x/ inferred ',"root_cause":"nav","design_impact":true'),$(f UX-009 page:/shop/x/ m),
$(f UX-014 page:/shop/x/ m),$(f UX-038 site m)]}
JSON
cat >agents/wp-audit-seo.json <<'JSON'
{"category":"seo","checks_executed":["SEO-031"],"findings":[],
"measurements":[{"check":"SEO-031","population":"sitemap","total":2,"measured":1,"failing":0,"missed":["page:/shop/x/"]}]}
JSON
echo "{\"site\":\"demo\",\"date\":\"2026-10-08\",\"findings\":[$(f UX-006 page:shop/x/ measured ',"category":"usability","design_impact":false,"measured":true'),$(f UX-052 site m ',"category":"seo","measured":true'),$(f UX-055 site m ',"category":"seo","measured":true')]}" >suite.json
echo '{"site":"demo","date":"2026-10-08"}' >run.json
# --summary counts a page held under two spellings once, by the entry the report goes by: the
# accepted one over its open twin, an open one over its closed twin.
sum() { node "$R" --summary --json --ledger ledger.json --out out | node -e 'const s=JSON.parse(require("fs").readFileSync(0));console.log([s.total,s.entries,s.by_status.accepted.total,s.by_status.resolved.total,s.open.total].join(" "))'; }
[ "$(sum)" = '9 13 1 0 8' ] || fail "--summary counts one page twice: $(sum)"
node "$R" --run run.json --merge suite.json --agents agents --ledger ledger.json --out out --format md --reconcile >log.txt \
  || fail "--reconcile exited non-zero"
st() { node -e 'const e=JSON.parse(require("fs").readFileSync("ledger.json")).findings.filter(e=>e.check+":"+e.resource===process.argv[1]);console.log(e.map(x=>x.status).join("+")||"absent")' "$1"; }
is() { [ "$(st "$1")" = "$2" ] || fail "$1 is $(st "$1"), expected $2"; }
is UX-006:page:home still_failing
is UX-006:page:shop/x/ still_failing
is UX-006:page:home/ resolved                 # the page /home/ is not the front page
is UX-014:page:shop/x resolved                # closed under a third spelling: not counted twice
is UX-038:'page:8 paginas' still_failing
is UX-052:page:_sitio-g2 still_failing
is UX-055:page:shop/x/ still_failing          # a site-level criterion that failed on one page
is UX-009:page:shop/x/ accepted
is UX-009:page:/shop/x/ accepted              # the decision on one spelling reaches the open other
grep -Fq 'reconcile accepted UX-009:page:/shop/x/' log.txt || fail "an entry took a decision and no line says so"
node -e 'const e=JSON.parse(require("fs").readFileSync("ledger.json")).findings.find(e=>e.check==="UX-009"&&e.resource==="page:/shop/x/");process.exit(e.accepted_reason==="decided"&&e.previous_status==="still_failing"?0:1)' \
  || fail "the twin took the decision without its reason, or without the status --unaccept restores"
is UX-009:page:shop/x resolved                # a closed one is not reopened by the decision
is UX-014:page:shop/x/ still_failing
is UX-014:page:/shop/x/ still_failing
is SEO-031:page:shop/x/ still_failing         # its page is among the ones the count missed
grep -Fq 'reconcile total: 0 new,' log.txt || fail "a known defect was added as new: $(grep 'reconcile total' log.txt)"
# Two spellings of one entry in an older ledger move together.
node -e 'const e=JSON.parse(require("fs").readFileSync("ledger.json")).findings.filter(e=>e.check==="UX-014"&&e.status!=="resolved");process.exit(e.every(x=>x.last_seen)?0:1)' \
  || fail "one of two entries for the same page was not updated"

# --- one defect, one row: the measured copy wins and keeps the agent's root cause ---
node -e '
const f=JSON.parse(require("fs").readFileSync("out/informe-2026-10-08.json")).findings;
const two=f.filter(x=>x.check==="UX-006"&&/shop/.test(x.resource));
if(two.length!==1){console.error("rows: "+two.length);process.exit(1)}
if(two[0].message!=="measured"||two[0].root_cause!=="nav"||two[0].design_impact!==true||!/superseded an inferred finding/.test(two[0].evidence||"")){console.error(JSON.stringify(two[0]));process.exit(1)}
const acc=f.filter(x=>x.check==="UX-009");
if(acc.length!==1||acc[0].status!=="accepted"){console.error("UX-009 "+JSON.stringify(acc));process.exit(1)}' \
  || fail "the suite's and the agent's copy of one defect are not one row, or an accepted defect came back"

# --- a decision reaches the entry whichever spelling is typed ---
node "$R" --unaccept 'UX-009:page:/shop/x/' --ledger ledger.json --out out >/dev/null || fail "--unaccept refused the id the report prints"
is UX-009:page:shop/x/ still_failing
is UX-009:page:/shop/x/ still_failing
node "$R" --accept 'UX-006:page:/' --reason r --ledger ledger.json --out out >/dev/null || fail "--accept refused the id the report prints"
is UX-006:page:home accepted
is UX-006:page:/ absent
is UX-014:page:shop/x resolved

# --- a comma list that starts with a site-level criterion keeps every id ---
# Any page of such a criterion reads as `site`, so the whole list once passed for its first id.
/bin/cp -f ledger.json before.json
if node "$R" --accept 'UX-038:page:/shop/x/,UX-009:page:/typo/' --reason r --ledger ledger.json --out out >/dev/null 2>typo.txt; then
  fail "a wrong second id in a list was dropped without an error"
fi
grep -Fq 'UX-009:page:/typo/' typo.txt || fail "the error does not name the wrong id: $(cat typo.txt)"
cmp -s ledger.json before.json || fail "a list with a wrong id still changed the ledger"
node "$R" --accept 'UX-038:page:/shop/x/,UX-009:page:/shop/x/' --reason r --ledger ledger.json --out out >/dev/null \
  || fail "--accept refused a list of two known ids"
is UX-038:'page:8 paginas' accepted
is UX-009:page:shop/x/ accepted

# --- the site-level list is the suite's own ---
node --input-type=module -e '
import { createRequire } from "node:module";
const root = process.argv[1];
const { SITIO, esResumenLighthouse } = createRequire(import.meta.url)(root + "/templates/audit-suite/lib/plan.js");
const { siteLevelCheck } = await import(root + "/bin/lib/audit-schema.mjs");
const bad = [];
for (let n = 1; n <= 58; n += 1) if (siteLevelCheck("UX-" + String(n).padStart(3, "0")) !== SITIO.has(String(n))) bad.push(n);
for (let n = 1; n <= 7; n += 1) if (siteLevelCheck("PERF-LH-41-" + n) !== esResumenLighthouse("41." + n)) bad.push("41." + n);
if (bad.length) { console.error("differs on: " + bad.join(" ")); process.exit(1); }' "$root" \
  || fail "siteLevelCheck in audit-schema.mjs and the suite's plan.js disagree"
echo PASS
