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
{"check":"SEC-033","resource":"wp-config.php","status":"accepted","severity":"INFO","accepted_reason":"decided"},
{"check":"SEC-034","resource":"page:/contact","status":"accepted","severity":"INFO","accepted_reason":"decided"},
{"check":"SEC-035","resource":"page:/a","status":"still_failing","severity":"INFO","first_seen":"2026-01-01T00:00:00Z"},
{"check":"SEC-036","resource":"site","status":"still_failing","severity":"INFO","first_seen":"2026-01-01T00:00:00Z"},
{"check":"SEC-037","resource":"a.btn","status":"still_failing","severity":"INFO","first_seen":"2026-01-01T00:00:00Z"},
{"check":"SEC-038","resource":"cdn.one.example","status":"still_failing","severity":"INFO","first_seen":"2026-01-01T00:00:00Z"},
{"check":"SEC-039","resource":"xmlrpc.enabled","status":"still_failing","severity":"INFO","first_seen":"2026-10-01T00:00:00Z"}]}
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
{"check":"SEC-032","resource":"page:/stay/","severity":"INFO","ownership":"setting","category":"security","message":"m"},
{"check":"SEC-035","resource":"page:/a","severity":"INFO","ownership":"setting","category":"security","message":"m"},
{"check":"SEC-036","resource":"site","severity":"INFO","ownership":"setting","category":"security","message":"m"}]}
JSON
R=$root/bin/audit-report.mjs
node "$R" --run out-prev.json --site-root site --out out >/dev/null || fail "the previous run did not render"
cat >agents/wp-audit-security.json <<'JSON'
{"category":"security","checks_executed":["SEC-021","SEC-030","SEC-031","SEC-032","SEC-033","SEC-034","SEC-035","SEC-036","SEC-037","SEC-038","SEC-039"],"findings":[
{"check":"SEC-039","resource":"option:xmlrpc_enabled","severity":"INFO","ownership":"setting","message":"m"},
{"check":"SEC-037","resource":"p.lead","severity":"INFO","ownership":"setting","message":"m"},
{"check":"SEC-038","resource":"cdn.two.example","severity":"INFO","ownership":"setting","message":"m"},
{"check":"SEC-034","resource":"page:/about","severity":"INFO","ownership":"setting","message":"m"},
{"check":"SEC-035","resource":"page:/b","severity":"INFO","ownership":"setting","message":"m"},
{"check":"SEC-036","resource":"http://demo.example.test/","severity":"INFO","ownership":"setting","message":"m"},
{"check":"SEC-021","resource":"http://demo.example.test/","severity":"WARNING","ownership":"setting","message":"m"},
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
[ "$(st SEC-021:site)" = still_failing ] || fail "SEC-021 vs the home URL: $(st SEC-021:site)"
[ "$(st SEC-021:http://demo.example.test/)" = absent ] || fail "SEC-021 was added as a second entry"
[ "$(st SEO-052:wp_options.blogname)" = still_failing ] || fail "SEO-052 under another option: $(st SEO-052:wp_options.blogname)"
[ "$(st SEC-030:https://Demo.Example.test/a/)" = still_failing ] || fail "a normalised URL did not match its entry"
[ "$(st SEC-030:site)" = still_failing ] || fail "the site URL did not match \`site\`"
[ "$(st SEC-031:page:/a/)" = still_failing ] || fail "a trailing slash made page:/a a new defect"
[ "$(st SEC-032:page:/old/)" = resolved ] || fail "a page that is really gone no longer resolves"
[ "$(st SEC-032:page:/stay/)" = still_failing ] || fail "SEC-032 page:/stay"
[ "$(st SEC-033:wp-config.php)" = accepted ] || fail "an accepted entry moved"
grep -Fq 'reconcile total: 4 new, 9 still failing, 0 reopened, 4 resolved' log.txt || fail "unexpected totals: $(grep 'reconcile total' log.txt)"
grep -Fq 'reconcile matched SEO-052:wp_options.blogname' log.txt || fail "the single-resource match is not printed"
count=$(node -e 'console.log(JSON.parse(require("fs").readFileSync("site/.wp-audit-findings.json")).findings.length)')
[ "$(st SEC-034:page:/contact)" = accepted ] || fail "an accepted entry swallowed a new finding on another page"
[ "$(st SEC-034:page:/about)" = new ] || fail "a new page under an accepted check was not added as new"
[ "$(st SEC-035:page:/a)" = resolved ] || fail "a fixed page was not resolved because another page appeared"
[ "$(st SEC-035:page:/b)" = new ] || fail "a new page was swallowed by the entry of another page"
[ "$(st SEC-036:site)" = still_failing ] || fail "site vs the home URL no longer pairs"
[ "$(st SEC-037:a.btn)" = resolved ] || fail "a fixed selector was paired with another selector: $(st SEC-037:a.btn)"
[ "$(st SEC-037:p.lead)" = new ] || fail "a new selector was swallowed by another selector's entry"
[ "$(st SEC-038:cdn.one.example)" = resolved ] || fail "a fixed host was paired with another host: $(st SEC-038:cdn.one.example)"
[ "$(st SEC-038:cdn.two.example)" = new ] || fail "a new host was swallowed by another host's entry"
[ "$(st SEC-039:xmlrpc.enabled)" = still_failing ] || fail "an option id with a dot no longer pairs: $(st SEC-039:xmlrpc.enabled)"
[ "$count" = 19 ] || fail "the ledger grew to $count entries (19 expected)"
# The report's own comparison: one resolved (the page that went away), nothing new.
node -e '
const j=JSON.parse(require("fs").readFileSync("out/informe-2026-01-08.json"));
if(j.findings.length!==13)process.exit(1)' || fail "the sidecar does not hold the 13 findings of this run"
md=out/informe-2026-01-08.md
section() { awk -v h="$1" 'index($0, "- **" h) == 1 {f=1; print; next} /^- \*\*|^## /{f=0} f' "$md"; }
res=$(section 'Resolved since')
new=$(section 'New since')
case "$res" in *'SEC-032:page:/old/'*) ;; *) fail "the report does not list the page that went away as resolved" ;; esac
case "$res" in *SEC-021*) fail "the report lists SEC-021 as resolved" ;; esac
for id in SEC-034:page:/about SEC-035:page:/b; do case "$new" in *"$id"*) ;; *) fail "the report does not list $id as new" ;; esac; done
for id in SEC-021 SEC-030 SEC-031 SEC-036 SEO-052; do case "$new" in *"$id"*) fail "the report lists $id as new though the previous run had it" ;; esac; done
echo PASS
