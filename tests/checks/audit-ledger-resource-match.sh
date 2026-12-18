#!/usr/bin/env bash
# The same defect gets a different resource name from one run to the next (`site` once, a URL
# the next time; `wp_options.blogname`, then another option), so --reconcile marked the old
# entry resolved and added the same defect as new, and the report said "resolved" and "new"
# for one defect. A check with exactly one open ledger entry and one finding in the run is one
# defect whatever the resource says; resources are also compared normalised (scheme, host
# case, trailing slash, the site's own URL == `site`). Several entries per check still match
# by identity, so a page that really went away still resolves.
set -euo pipefail
. "$(dirname "$0")/../lib/assert.sh"
cd "$(dirname "$0")/../.." || exit 1
require_tool node
root=$PWD tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
mkdir site agents
echo '{"project":{"slug":"demo"},"wordpress":{"url":"http://demo.example.test"},"languages":{"primary":"en"}}' >site/.wp-create.json
cat >site/.wp-audit-findings.json <<'JSON'
{"ledger_version":1,"findings":[
{"check":"SEC-021","resource":"site","status":"still_failing","severity":"WARNING","first_seen":"2026-01-01T00:00:00Z"},
{"check":"SEO-052","resource":"wp_options.blogname","status":"new","severity":"INFO","first_seen":"2026-01-01T00:00:00Z"},
{"check":"SEC-030","resource":"https://Demo.Example.test/a/","status":"still_failing","severity":"INFO","first_seen":"2026-01-01T00:00:00Z"},
{"check":"SEC-030","resource":"site","status":"still_failing","severity":"INFO","first_seen":"2026-01-01T00:00:00Z"},
{"check":"SEC-031","resource":"page:/a/","status":"still_failing","severity":"INFO","first_seen":"2026-01-01T00:00:00Z"},
{"check":"SEC-031","resource":"page:/b/","status":"still_failing","severity":"INFO","first_seen":"2026-01-01T00:00:00Z"},
{"check":"SEC-032","resource":"page:/old/","status":"still_failing","severity":"INFO","first_seen":"2026-01-01T00:00:00Z"},
{"check":"SEC-032","resource":"page:/stay/","status":"still_failing","severity":"INFO","first_seen":"2026-01-01T00:00:00Z"},
{"check":"SEC-033","resource":"wp-config.php","status":"accepted","severity":"INFO","accepted_reason":"decided"}]}
JSON
# What the previous audit's report held, so the report's own comparison is exercised too.
cat >out-prev.json <<'JSON'
{"site":"demo","date":"2026-01-01","checks_executed":["SEC-021","SEO-052","SEC-030","SEC-031","SEC-032","SEC-033"],"findings":[
{"check":"SEC-021","resource":"site","severity":"WARNING","ownership":"setting","category":"security","message":"m"},
{"check":"SEO-052","resource":"wp_options.blogname","severity":"INFO","ownership":"setting","category":"seo","message":"m"},
{"check":"SEC-030","resource":"https://Demo.Example.test/a/","severity":"INFO","ownership":"setting","category":"security","message":"m"},
{"check":"SEC-030","resource":"site","severity":"INFO","ownership":"setting","category":"security","message":"m"},
{"check":"SEC-031","resource":"page:/a/","severity":"INFO","ownership":"setting","category":"security","message":"m"},
{"check":"SEC-031","resource":"page:/b/","severity":"INFO","ownership":"setting","category":"security","message":"m"},
{"check":"SEC-032","resource":"page:/old/","severity":"INFO","ownership":"setting","category":"security","message":"m"},
{"check":"SEC-032","resource":"page:/stay/","severity":"INFO","ownership":"setting","category":"security","message":"m"}]}
JSON
R=$root/bin/audit-report.mjs
node "$R" --run out-prev.json --site-root site --out out >/dev/null || fail "the previous run did not render"
cat >agents/wp-audit-security.json <<'JSON'
{"category":"security","checks_executed":["SEC-021","SEC-030","SEC-031","SEC-032","SEC-033"],"findings":[
{"check":"SEC-021","resource":"http://demo.example.test/wp-content/uploads/","severity":"WARNING","ownership":"setting","message":"m"},
{"check":"SEC-030","resource":"http://demo.example.test/a","severity":"INFO","ownership":"setting","message":"m"},
{"check":"SEC-030","resource":"http://DEMO.example.test/","severity":"INFO","ownership":"setting","message":"m"},
{"check":"SEC-031","resource":"page:/a","severity":"INFO","ownership":"setting","message":"m"},
{"check":"SEC-031","resource":"page:/b","severity":"INFO","ownership":"setting","message":"m"},
{"check":"SEC-032","resource":"page:/stay","severity":"INFO","ownership":"setting","message":"m"}]}
JSON
cat >agents/wp-audit-seo.json <<'JSON'
{"category":"seo","checks_executed":["SEO-052"],"findings":[
{"check":"SEO-052","resource":"option:wpseo_titles.website_name","severity":"INFO","ownership":"setting","message":"m"}]}
JSON
echo '{"site":"demo","date":"2026-01-08"}' >run.json
node "$R" --run run.json --agents agents --site-root site --out out --format md --reconcile >log.txt || fail "--reconcile exited non-zero"
st() { node -e 'const l=JSON.parse(require("fs").readFileSync("site/.wp-audit-findings.json"));const e=l.findings.filter(e=>e.check+(e.resource?":"+e.resource:"")==process.argv[1]);console.log(e.length?e.map(x=>x.status).join("+"):"absent")' "$1"; }
[ "$(st SEC-021:site)" = still_failing ] || fail "SEC-021 under another resource: $(st SEC-021:site)"
[ "$(st SEC-021:http://demo.example.test/wp-content/uploads/)" = absent ] || fail "SEC-021 was added as a second entry"
[ "$(st SEO-052:wp_options.blogname)" = still_failing ] || fail "SEO-052 under another option: $(st SEO-052:wp_options.blogname)"
[ "$(st SEC-030:https://Demo.Example.test/a/)" = still_failing ] || fail "a normalised URL did not match its entry"
[ "$(st SEC-030:site)" = still_failing ] || fail "the site URL did not match \`site\`"
[ "$(st SEC-031:page:/a/)" = still_failing ] || fail "a trailing slash made page:/a a new defect"
[ "$(st SEC-032:page:/old/)" = resolved ] || fail "a page that is really gone no longer resolves"
[ "$(st SEC-032:page:/stay/)" = still_failing ] || fail "SEC-032 page:/stay"
[ "$(st SEC-033:wp-config.php)" = accepted ] || fail "an accepted entry moved"
grep -Fq 'reconcile total: 0 new, 7 still failing, 0 reopened, 1 resolved' log.txt || fail "unexpected totals: $(grep 'reconcile total' log.txt)"
grep -Fq 'reconcile matched SEC-021:site' log.txt || fail "the single-resource match is not printed"
count=$(node -e 'console.log(JSON.parse(require("fs").readFileSync("site/.wp-audit-findings.json")).findings.length)')
[ "$count" = 9 ] || fail "the ledger grew to $count entries (9 expected)"
# The report's own comparison: one resolved (the page that went away), nothing new.
node -e '
const j=JSON.parse(require("fs").readFileSync("out/informe-2026-01-08.json"));
if(j.findings.length!==7)process.exit(1)' || fail "the sidecar does not hold the 7 findings of this run"
md=out/informe-2026-01-08.md
section() { awk -v h="$1" 'index($0, "- **" h) == 1 {f=1; print; next} /^- \*\*|^## /{f=0} f' "$md"; }
res=$(section 'Resolved since')
new=$(section 'New since')
case "$res" in *'SEC-032:page:/old/'*) ;; *) fail "the report does not list the page that went away as resolved" ;; esac
case "$res" in *SEC-021*) fail "the report lists SEC-021 as resolved" ;; esac
case "$new" in *'New since the previous run:** 0'*) ;; *) fail "the report lists a defect as new that was in the previous run: $new" ;; esac
echo PASS
