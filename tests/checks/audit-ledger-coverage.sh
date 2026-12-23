#!/usr/bin/env bash
# `--reconcile` closed every open entry of a check as soon as any report listed that check in
# `checks_executed`. Two ways that lied in one real audit: a shard that read four plugins closed
# the findings of all the others (19 of the 34 re-read by hand were still there), and codes the
# catalog had since given to another check closed what an older audit had filed under them.
set -euo pipefail
. "$(dirname "$0")/../lib/assert.sh"
cd "$(dirname "$0")/../.." || exit 1
need_token skills/wp-audit-run/references/dispatch.md 'paths_covered' "the dispatch prompt does not ask for paths_covered"
need_token skills/wp-audit-run/references/dispatch.md 'never `inc/x.php:12`' "the dispatch prompt does not ask for code files from the site root"
need_token skills/wp-audit-standards/SKILL.md 'paths_covered' "the report contract does not define paths_covered"
need_token skills/wp-audit-run/references/ledger.md 'paths_covered' "ledger.md does not say a path outside the run stays open"
need_token skills/wp-audit-run/references/ledger.md 'check-since.json' "ledger.md does not explain entries older than their check"
require_tool node
root=$PWD tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
R=$root/bin/audit-report.mjs

# Every catalog id has a date, or the rule below cannot tell a reused code from its first use.
node --input-type=module -e '
import { readFileSync } from "node:fs";
const { catalogIds } = await import(process.argv[1] + "/bin/lib/audit-schema.mjs");
const table = JSON.parse(readFileSync(process.argv[1] + "/bin/lib/check-since.json", "utf8"));
const listed = Object.values(table).flat();
const missing = [...catalogIds()].filter((id) => !listed.includes(id));
const twice = listed.filter((id, i) => listed.indexOf(id) !== i);
const bad = Object.keys(table).filter((k) => k !== "origin" && !/^\d{4}-\d{2}-\d{2}$/.test(k));
if (missing.length) { console.log("add these catalog ids to bin/lib/check-since.json under the date they entered: " + missing.join(" ")); process.exit(1); }
if (twice.length || bad.length) { console.log("check-since.json: repeated ids or bad dates: " + [...twice, ...bad].join(" ")); process.exit(1); }
' "$root" || fail "bin/lib/check-since.json does not match the catalogs"

cd "$tmp"
mkdir -p site/wp-content/themes/{child,parent}/inc site/wp-content/themes/stock site/wp-content/plugins/skipped/includes agents
touch site/wp-content/themes/{child/inc/mine,parent/inc/theirs,child/both,parent/both,child/own,stock/own}.php site/wp-content/plugins/skipped/includes/p.php
mkdir -p site/wp-content/mu-plugins site/wp-content/plugins/read/lib; touch site/wp-content/plugins/read/lib/r.php
touch site/wp-content/themes/stock/old.php site/wp-content/mu-plugins/loader.php site/wp-content/plugins/{hello,seen}.php
printf '/*\nTheme Name: Child\nTemplate: parent\n*/\n' >site/wp-content/themes/child/style.css
st() { node -e 'const l=JSON.parse(require("fs").readFileSync(process.argv[1]));const e=l.findings.find(e=>e.check+":"+e.resource==process.argv[2]);console.log(e?e.status:"absent")' "$1" "$2"; }
expect() { local got; got=$(st "$1" "$2"); [ "$got" = "$3" ] || fail "$4 ($2 is $got, expected $3)"; }

cat >base.json <<'JSON'
{"ledger_version":1,"findings":[
{"check":"SEC-003","resource":"wp-content/plugins/read/a.php:10","status":"still_failing","severity":"WARNING"},
{"check":"SEC-003","resource":"wp-content/plugins/read-not/a.php:10","status":"still_failing","severity":"WARNING"},
{"check":"SEC-003","resource":"file:wp-content/plugins/skipped/a.php:67,270 ; wp-content/plugins/read/b.php","status":"new","severity":"WARNING"},
{"check":"SEC-003","resource":"/srv/www/site/wp-content/themes/child/functions.php:3","status":"new","severity":"WARNING"},
{"check":"SEC-003","resource":"inc/mine.php:3","status":"new","severity":"WARNING"},
{"check":"SEC-003","resource":"inc/theirs.php:3","status":"new","severity":"WARNING"},
{"check":"SEC-003","resource":"inc/deleted.php:3","status":"new","severity":"WARNING"},
{"check":"SEC-003","resource":"includes/p.php:3","status":"new","severity":"WARNING"},
{"check":"SEC-003","resource":"both.php:3","status":"new","severity":"WARNING"},
{"check":"SEC-003","resource":"own.php:3","status":"new","severity":"WARNING"},
{"check":"SEC-003","resource":"old.php:3","status":"new","severity":"WARNING"},
{"check":"SEC-003","resource":"loader.php:3","status":"new","severity":"WARNING"},
{"check":"SEC-003","resource":"hello.php:3","status":"new","severity":"WARNING"},
{"check":"SEC-003","resource":"plugins/read/a.php:4","status":"new","severity":"WARNING"},
{"check":"SEC-003","resource":"plugins/skipped/a.php:4","status":"new","severity":"WARNING"},
{"check":"SEC-003","resource":"read/lib/r.php:4","status":"new","severity":"WARNING"},
{"check":"SEC-003","resource":"skipped/includes/p.php:4","status":"new","severity":"WARNING"},
{"check":"SEC-003","resource":"child/own.php:4","status":"new","severity":"WARNING"},
{"check":"SEC-003","resource":"parent/both.php:4","status":"new","severity":"WARNING"},
{"check":"SEC-003","resource":"seen.php:3","status":"new","severity":"WARNING"},
{"check":"SEC-003","resource":"inc/theirs.php:prefix_init","status":"new","severity":"WARNING"},
{"check":"SEC-007","resource":"wp-config.php:73","status":"new","severity":"WARNING"},
{"check":"SEC-036","resource":"wp_options.siteurl","status":"new","severity":"WARNING"}]}
JSON
printf '{"site":"demo","date":"2026-12-01","categories":["security"]}' >meta.json
cat >agents/wp-audit-security-editable.json <<'JSON'
{"category":"security","checks_executed":["SEC-003","SEC-007","SEC-036"],"paths_covered":["wp-content/themes/child/"],"findings":[]}
JSON
cat >agents/wp-audit-security-vendor.json <<'JSON'
{"category":"security","checks_executed":["SEC-003"],"paths_covered":["wp-content/plugins/read","wp-content/plugins/seen.php"],"findings":[]}
JSON
run() { node "$R" --run "${3:-meta.json}" --agents agents --out "$1" --ledger "$2" --site-root site --lang en --reconcile >"$1.log" 2>&1 || fail "render $1 failed: $(cat "$1.log")"; }
/bin/cp -f base.json l1.json; run o1 l1.json
expect l1.json 'SEC-003:wp-content/plugins/read/a.php:10' resolved "a covered file was not resolved"
expect l1.json 'SEC-003:wp-content/plugins/read-not/a.php:10' still_failing "a file outside every declared path was closed"
expect l1.json 'SEC-003:file:wp-content/plugins/skipped/a.php:67,270 ; wp-content/plugins/read/b.php' new "an entry naming two files closed with one of them unread"
expect l1.json 'SEC-003:/srv/www/site/wp-content/themes/child/functions.php:3' resolved "an absolute path was not matched"
expect l1.json 'SEC-003:inc/mine.php:3' resolved "a theme-relative file of a covered theme was not resolved"
expect l1.json 'SEC-003:inc/theirs.php:3' new "a theme-relative file of an unread theme was closed"
expect l1.json 'SEC-003:inc/deleted.php:3' resolved "a deleted theme file was not resolved"
expect l1.json 'SEC-003:includes/p.php:3' new "a file only an unread plugin has was closed as a deleted theme file"
expect l1.json 'SEC-003:both.php:3' new "a file the unread parent theme also has was closed"
expect l1.json 'SEC-003:own.php:3' resolved "an unrelated theme on disk kept an entry open"
expect l1.json 'SEC-003:old.php:3' new "a file only an undeclared theme has was closed as a deleted theme file"
expect l1.json 'SEC-003:loader.php:3' new "a loose must-use plugin nobody read was closed as a deleted theme file"
expect l1.json 'SEC-003:hello.php:3' new "a loose plugin file nobody read was closed as a deleted theme file"
expect l1.json 'SEC-003:seen.php:3' resolved "a loose plugin file that was read did not close"
expect l1.json 'SEC-003:plugins/read/a.php:4' resolved "a path written from wp-content was not matched"
expect l1.json 'SEC-003:plugins/skipped/a.php:4' new "a path written from wp-content closed with its plugin unread"
expect l1.json 'SEC-003:read/lib/r.php:4' resolved "a path that starts at the plugin folder was not matched"
expect l1.json 'SEC-003:skipped/includes/p.php:4' new "a path that starts at the plugin folder closed with its plugin unread"
expect l1.json 'SEC-003:child/own.php:4' resolved "a path that starts at the theme folder was not matched"
expect l1.json 'SEC-003:parent/both.php:4' new "a path that starts at the theme folder closed with its theme unread"
expect l1.json 'SEC-003:inc/theirs.php:prefix_init' new "a file named with a function was not seen as a file"
expect l1.json 'SEC-007:wp-config.php:73' resolved "a root file is not part of the declared code and must close"
expect l1.json 'SEC-036:wp_options.siteurl' resolved "an option entry must not depend on paths"
grep >/dev/null -c 'outside the paths' o1.log || fail "the log does not say why the entry stayed open"

# With no WordPress under --site-root, nothing proves which theme a relative path is in.
/bin/cp -f base.json l0.json; mkdir empty
node "$R" --run meta.json --agents agents --out o0 --ledger l0.json --site-root empty --lang en --reconcile >/dev/null
expect l0.json 'SEC-003:inc/mine.php:3' new "a relative path closed with no theme to look in"

# The parent's run file repeats the union of the ids: it must not widen what the shards read.
printf '{"site":"demo","date":"2026-12-01","categories":["security"],"checks_executed":["SEC-003","SEC-007","SEC-036"]}' >union.json
/bin/cp -f base.json l2.json; run o2 l2.json union.json
expect l2.json 'SEC-003:wp-content/plugins/read-not/a.php:10' still_failing "checks_executed in the run file undid paths_covered"

# A shard that declares nothing closes no code file, and says so; a whole-category report does.
printf '{"category":"security","checks_executed":["SEC-003"],"findings":[]}' >agents/wp-audit-security-vendor.json
/bin/cp -f base.json l3.json; run o3 l3.json
expect l3.json 'SEC-003:wp-content/plugins/read/a.php:10' still_failing "a shard with no paths_covered closed a file"
grep >/dev/null -c 'wp-audit-security-vendor.json.*paths_covered' o3.log || fail "no warning for a shard without paths_covered"
# Shards may also come as an array in one file; reports of different categories there are whole ones.
/bin/rm -f agents/*; printf '[{"checks_executed":["SEC-003"],"paths_covered":["wp-content/themes/child"],"findings":[]},{"checks_executed":["SEC-003"],"findings":[]}]' >agents/wp-audit-security.json
/bin/cp -f base.json l3b.json; run o3b l3b.json
expect l3b.json 'SEC-003:wp-content/plugins/read-not/a.php:10' still_failing "a shard in an array with no paths_covered closed a file"
printf '[{"category":"security","checks_executed":["SEC-003"],"findings":[]},{"category":"seo","checks_executed":["SEO-001"],"findings":[]}]' >agents/wp-audit-security.json
/bin/cp -f base.json l3c.json; run o3c l3c.json
expect l3c.json 'SEC-003:wp-content/plugins/read-not/a.php:10' resolved "whole reports of two categories in one file were taken for shards"
/bin/rm -f agents/*; printf '{"category":"security","checks_executed":["SEC-003"],"findings":[]}' >agents/wp-audit-security.json
/bin/cp -f base.json l4.json; run o4 l4.json
expect l4.json 'SEC-003:wp-content/plugins/read-not/a.php:10' resolved "a whole-category report no longer resolves"
printf '{"category":"security","checks_executed":["SEC-003"],"paths_covered":"wp-content","findings":[]}' >agents/wp-audit-security.json
node "$R" --run meta.json --agents agents --out o5 --ledger l4.json >/dev/null 2>&1 && fail "paths_covered as a string was accepted"

# The report's comparison follows the same rule, and so does a re-render from the sidecar.
finding='{"check":"SEC-003","resource":"wp-content/plugins/read-not/a.php:10","severity":"WARNING","ownership":"code","message":"m","evidence":"e"}'
printf '{"category":"security","checks_executed":["SEC-003"],"findings":[%s]}' "$finding" >agents/wp-audit-security.json
printf '{"ledger_version":1,"findings":[]}' >l6.json; run o6 l6.json
printf '{"category":"security","checks_executed":["SEC-003"],"paths_covered":["wp-content/plugins/read"],"findings":[]}' >agents/wp-audit-security.json
printf '{"site":"demo","date":"2026-12-02","categories":["security"]}' >meta2.json; run o6 l6.json meta2.json
grep >/dev/null -cF '**Resolved since the previous run:** 0' o6/informe-2026-12-02.md || fail "the report calls an unread file resolved"
node "$R" --rerender --out o6 --ledger l6.json --site-root site --lang en >/dev/null
grep >/dev/null -cF '**Resolved since the previous run:** 0' o6/informe-2026-12-02.md || fail "a re-render calls an unread file resolved"

# A code the catalog took after the entry was written names another check.
/bin/rm -f agents/*; printf '{"category":"security","checks_executed":["SEC-048","SEC-003"],"findings":[{"check":"SEC-048","resource":"wp_cookies","severity":"WARNING","ownership":"code","message":"m","evidence":"cookie"}]}' >agents/wp-audit-security.json
cat >l7.json <<'JSON'
{"ledger_version":1,"findings":[
{"check":"SEC-048","resource":"wp_snippets","status":"new","severity":"WARNING","first_seen":"2026-10-12T00:00:00Z","evidence":"old meaning"},
{"check":"SEC-003","resource":"old","status":"new","severity":"WARNING","first_seen":"2026-01-01T00:00:00Z"}]}
JSON
printf '{"site":"demo","date":"2026-12-30","categories":["security"]}' >meta7.json; run o7 l7.json meta7.json
expect l7.json 'SEC-048:wp_snippets' new "a finding filed under a code before the catalog had it was closed or merged"
expect l7.json 'SEC-048:wp_cookies' new "the finding of the current check was not added on its own"
expect l7.json 'SEC-003:old' resolved "an original catalog id was treated as reused"
grep >/dev/null -c 'before .*SEC-048' o7.log || fail "the log does not say the code changed meaning"
# The same resource under the new meaning takes the entry over, and keeps the old evidence.
printf '{"category":"security","checks_executed":["SEC-048"],"findings":[{"check":"SEC-048","resource":"wp_snippets","severity":"WARNING","ownership":"code","message":"m","evidence":"cookie"}]}' >agents/wp-audit-security.json
run o8 l7.json meta7.json
node -e 'const e=JSON.parse(require("fs").readFileSync("l7.json")).findings.find(e=>e.resource=="wp_snippets");process.exit(e.evidence=="cookie"&&e.replaced_evidence=="old meaning"&&e.first_seen>"2026-10-13"?0:1)' \
  || fail "an entry taken over by the current check lost its old evidence or kept its old date"
# Two reports later the old finding is still not "resolved": the sidecar carries when it was seen.
printf '{"category":"security","checks_executed":["SEC-003"],"findings":[]}' >agents/wp-audit-security.json
printf '{"ledger_version":1,"findings":[]}' >l9.json
mkdir o9; printf '{"report_version":1,"date":"2026-10-12","site":"demo","categories":["security"],"unmeasured":[],"findings":[{"check":"SEC-048","resource":"wp_snippets","severity":"WARNING","ownership":"code","category":"security","message":"m"}]}' >o9/informe-2026-10-12.json
printf '{"category":"security","checks_executed":["SEC-048"],"findings":[]}' >agents/wp-audit-security.json
for d in 30 31; do printf '{"site":"demo","date":"2026-12-%s","categories":["security"]}' "$d" >m9.json; run o9 l9.json m9.json
  grep >/dev/null -cF '**Resolved since the previous run:** 0' "o9/informe-2026-12-$d.md" || fail "the 2026-12-$d report resolves a finding of another check"; done
echo PASS
