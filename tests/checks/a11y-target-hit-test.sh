#!/usr/bin/env bash
# A11Y-028 measured target size from getBoundingClientRect(), as axe's target-size does, so a
# control whose hit area is enlarged by an absolutely positioned ::before/::after (tappable at
# 24x24 already) was reported as failing. On a real audit of a whole list of "small" controls
# one really failed. bin/target-hit-test.mjs confirms by document.elementFromPoint at the
# 24px square centred on the control, and the agent must run it before it reports.
# Fixture: pseudo-enlarged control passes, small control fails, small control covered by a
# neighbour fails, a checkbox answered by its label passes, an inline link is exempt.
set -euo pipefail
cd "$(dirname "$0")/../.."
. tests/lib/assert.sh

tool=bin/target-hit-test.mjs
[ -f "$tool" ] || fail "$tool missing"
a=agents/wp-audit-a11y.md
grep -Fq 'bin/target-hit-test.mjs' "$a" || fail "$a does not run the hit test before reporting A11Y-028"
grep -Fq 'only a control that misses' "$a" || fail "$a does not say that only a missed hit test is reported"
grep -Fq '### `target-hit-test.mjs`' docs/exit-codes.md || fail "docs/exit-codes.md lacks target-hit-test.mjs"

no_browser() {
  [ "${CHECKS_REQUIRE_BROWSER:-0}" = 1 ] && fail "CHECKS_REQUIRE_BROWSER=1 and $1"
  echo "PASS (static only -- the hit test was NOT exercised in a browser: $1)"
  echo "  To run it for real: PLAYWRIGHT_CORE=\"\$(npm root -g)/@playwright/test/node_modules/playwright-core\" bash $0"
  exit 0
}
command -v node >/dev/null || no_browser "no node"
node bin/lib/browsers.mjs chromium >/dev/null 2>&1 || no_browser "no existing Chromium"
if [ -z "${PLAYWRIGHT_CORE:-}" ] && ! node -e "import('playwright-core')" >/dev/null 2>&1; then
  no_browser "no playwright-core"
fi

tmp=$(mktemp -d)
trap 'kill "${srv:-}" 2>/dev/null || true; rm -rf "$tmp"' EXIT
cat >"$tmp/server.mjs" <<'JS'
import http from 'node:http';
import { readFileSync } from 'node:fs';
const f = process.argv[2];
const srv = http.createServer((q, r) => { r.writeHead(200, { 'content-type': 'text/html' }); r.end(readFileSync(f)); });
srv.listen(0, '127.0.0.1', () => console.log(srv.address().port));
JS
node "$tmp/server.mjs" tests/fixtures/target-hit-test/index.html >"$tmp/port" &
srv=$!
for _ in $(seq 50); do [ -s "$tmp/port" ] && break; sleep 0.1; done
[ -s "$tmp/port" ] || fail "fixture server did not start"
site="http://127.0.0.1:$(cat "$tmp/port")"

rc=0
node "$tool" --site "$site" --pages / --viewports desktop,mobile --out "$tmp/r.json" 2>"$tmp/err" || rc=$?
[ "$rc" = 1 ] || { cat "$tmp/err"; fail "expected exit 1 (failing controls in the fixture), got $rc"; }
j() { node -e "const r=JSON.parse(require('fs').readFileSync('$tmp/r.json','utf8'));$1"; }
for vp in desktop mobile; do
  d="const P=r.pages.find(x=>x.viewport==='$vp');const f=P.failing.map(x=>x.selector).join('|'),k=P.rescued.map(x=>x.selector).join('|');"
  j "$d if(!/#enlarged/.test(k)||/#enlarged/.test(f)){console.log(f,'//',k);process.exit(1)}" \
    || fail "$vp: the control enlarged by ::before was not rescued by the hit test"
  j "$d if(!/#small/.test(f)){console.log(f);process.exit(1)}" || fail "$vp: the small control did not fail"
  j "$d const c=P.failing.find(x=>/#covered/.test(x.selector));if(!c||!c.missed.length||!c.missed[0].hit){console.log(f);process.exit(1)}" \
    || fail "$vp: the small control covered by a neighbour did not fail with the point and the element that took it"
  j "$d if(!/#chk/.test(k)||/#chk/.test(f)){console.log(f,'//',k);process.exit(1)}" || fail "$vp: a checkbox answered by its label did not pass"
  j "$d if(/#inline|#fine/.test(f+k))process.exit(1)" || fail "$vp: an inline link or a 40px button was tested"
done
echo PASS
