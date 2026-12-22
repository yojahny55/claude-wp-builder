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
grep -Fq 'go in the report as UNMEASURED, never as a finding' "$a" || fail "$a does not say what to do with unmeasured and blocked entries"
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
import { readFileSync, existsSync } from 'node:fs';
const dir = process.argv[2];
const srv = http.createServer((q, r) => {
  // The sheet that hides the search panel: late.css arrives 1.2 s after it is asked for, hung.css never.
  if (q.url === '/late.css') { setTimeout(() => { r.writeHead(200, { 'content-type': 'text/css' }); r.end('.search{display:none}'); }, 1200); return; }
  if (q.url === '/hung.css') return;
  const name = q.url === '/' ? 'index' : q.url.replace(/^\/|\/$/g, '');
  const f = `${dir}/${name}.html`;
  if (!/^[a-z]+$/.test(name) || !existsSync(f)) { r.writeHead(404, { 'content-type': 'text/html' }); r.end(name === 'lost' ? '<a id="lost" href="/" style="display:block;width:12px;height:12px"></a>' : 'nope'); return; }
  r.writeHead(200, { 'content-type': 'text/html' }); r.end(readFileSync(f));
});
srv.listen(0, '127.0.0.1', () => console.log(srv.address().port));
JS
node "$tmp/server.mjs" tests/fixtures/target-hit-test >"$tmp/port" &
srv=$!
for _ in $(seq 50); do [ -s "$tmp/port" ] && break; sleep 0.1; done
[ -s "$tmp/port" ] || fail "fixture server did not start"
site="http://127.0.0.1:$(cat "$tmp/port")"
j() { node -e "const r=JSON.parse(require('fs').readFileSync('$tmp/r.json','utf8'));$1"; }
# run <expected exit> <args...>: runs the tool, leaves $tmp/r.json and $tmp/err
run() { want=$1; shift; rc=0; node "$tool" --site "$site" --out "$tmp/r.json" "$@" 2>"$tmp/err" || rc=$?
  [ "$rc" = "$want" ] || { cat "$tmp/err"; fail "expected exit $want, got $rc ($*)"; }; }

run 1 --pages / --viewports desktop,mobile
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

# 1. scroll-behavior: smooth on the root: probing must not happen mid-scroll.
run 0 --pages /smooth/ --viewports desktop,mobile
j "for(const P of r.pages){if(P.failing.length||!P.rescued.some(x=>/#enlarged/.test(x.selector))){console.log(JSON.stringify(P));process.exit(1)}}" \
  || fail "a control below the fold on a smooth-scrolling page was probed mid-scroll and reported as failing"

# 2 and 4. A parked skip link is unmeasured, never failing; an iframe is counted as not tested.
run 0 --pages /parked/ --viewports desktop
j "const P=r.pages[0];if(P.failing.length||!P.unmeasured.some(u=>/#skip/.test(u.selector)&&u.reason)||P.iframes!==1||!P.unmeasured.some(u=>u.selector==='iframe')){console.log(JSON.stringify(P));process.exit(1)}" \
  || fail "a parked skip link is not unmeasured with a reason, or the iframe was not reported"
grep -Fq 'UNMEASURED' "$tmp/err" || fail "stderr does not say what was not measured"

# 3. A cookie overlay covering the page: blocked_by, not failing; --hide / --dismiss measure underneath.
run 2 --pages /overlay/ --viewports desktop
j "const P=r.pages[0];if(P.failing.length||P.blocked_by.length!==1||P.blocked_by[0].controls!==12||!/cookie/.test(P.blocked_by[0].cover)){console.log(JSON.stringify(P));process.exit(1)}" \
  || fail "controls under a full-screen overlay are not reported as blocked_by the overlay"
for flag in "--hide #cookie" "--dismiss #accept"; do
  run 0 --pages /overlay/ --viewports desktop $flag
  j "const P=r.pages[0];if(P.failing.length||P.blocked_by.length||P.rescued.length!==12){console.log(JSON.stringify(P));process.exit(1)}" \
    || fail "$flag did not let the controls under the overlay be measured"
done

# 4. An open shadow root is walked: the enlarged control passes, the small one fails.
run 1 --pages /shadow/ --viewports desktop
j "const P=r.pages[0];if(!P.rescued.some(x=>/#sh-big/.test(x.selector))||!P.failing.some(x=>/#sh-small/.test(x.selector))){console.log(JSON.stringify(P));process.exit(1)}" \
  || fail "controls inside an open shadow root were not hit-tested"

# 5. A non-ok status is an unmeasured page, and exit 1 still lists what was not measured.
run 2 --pages /missing/ --viewports desktop
j "if(!/HTTP 404/.test(r.pages[0].error)||!r.unmeasured.length)process.exit(1)" || fail "a 404 page is not an unmeasured page"
run 1 --pages /,/missing/ --viewports desktop
j "if(!r.unmeasured.some(u=>/404/.test(u.reason)))process.exit(1)" || fail "exit 1 hid the page that was not measured"
grep -Fq 'UNMEASURED' "$tmp/err" || fail "stderr hides what was not measured when exit is 1"

# 6. A control earlier in the page but later in the DOM: the scroll left by the previous probe
# must not make it look parked above the document.
run 1 --pages /order/ --viewports desktop
j "const P=r.pages[0];if(P.failing.length!==2||P.unmeasured.length){console.log(JSON.stringify(P));process.exit(1)}" \
  || fail "a control above the last scroll position was taken for a parked one"

# 7. A page that grows on scroll ends, and says it was cut.
rc=0; timeout 60 node "$tool" --site "$site" --out "$tmp/r.json" --pages /grows/ --viewports desktop 2>"$tmp/err" || rc=$?
[ "$rc" = 1 ] || fail "a page with infinite scroll exited $rc, expected 1 (124 = it never ended)"
j "const P=r.pages[0];if(!P.failing.some(x=>/#small/.test(x.selector))||!P.unmeasured.some(u=>/grows on scroll/.test(u.reason))){console.log(JSON.stringify(P));process.exit(1)}" \
  || fail "a page with infinite scroll was not measured, or the cut was not reported"

# 8. An overlay covers the control and does not contain it. A fixed full-screen app shell, or the
# shared parent of many small controls, is neither: those controls fail.
run 1 --pages /shell/ --viewports desktop
j "const P=r.pages[0];if(P.blocked_by.length||!P.failing.some(x=>/#covered/.test(x.selector))){console.log(JSON.stringify(P));process.exit(1)}" \
  || fail "a control inside a fixed app shell was reported as blocked by the shell"
run 1 --pages /many/ --viewports desktop
j "const P=r.pages[0];if(P.blocked_by.length||P.failing.length!==12){console.log(JSON.stringify(P));process.exit(1)}" \
  || fail "twelve small controls in one container were reported as blocked by their own container"

# 9. The full-screen overlay is the host of a shadow root: found through the root.
run 2 --pages /hostcover/ --viewports desktop
j "const P=r.pages[0];if(P.failing.length||P.blocked_by.length!==1||!/cookie-banner/.test(P.blocked_by[0].cover)){console.log(JSON.stringify(P));process.exit(1)}" \
  || fail "an overlay that is a shadow host was not recognised"

# 10. A closed drawer clipped by overflow:hidden is out of reach, though a script can scroll it
# into view: unmeasured. An overflow:auto row is scrolled by the visitor: measured.
run 1 --pages /drawer/ --viewports desktop,mobile
j "for(const P of r.pages){const f=P.failing.map(x=>x.selector).join(),u=P.unmeasured.map(x=>x.selector).join();if(/#d\d/.test(f)||!['#d1','#d2','#d3'].every(i=>u.includes(i))||!['#r1','#r2','#r3'].every(i=>f.includes(i))){console.log(JSON.stringify(P));process.exit(1)}}" \
  || fail "a drawer clipped by overflow:hidden was measured, or a scrollable row was not"

# 11. Clipped means out of the visitor's reach, and nothing else: a far item of a scroller inside
# an overflow:hidden wrapper, a control whose wrapper moved while its neighbour was tested and a
# control under display:contents are all measured.
run 1 --pages /reach/ --viewports desktop,mobile
j "for(const P of r.pages){const f=P.failing.map(x=>x.selector).join(),u=P.unmeasured.map(x=>x.selector).join();if(!['#c1','#c2','#c3','#edge','#near','#k1'].every(i=>f.includes(i))||!u.includes('#d9')||f.includes('#d9')){console.log(JSON.stringify(P));process.exit(1)}}" \
  || fail "a reachable small control was set aside as clipped, or one in a closed drawer was not"

# 12. The spacing exception of WCAG 2.5.8: a small control with room around it misses the hit test
# and is exempt; two that touch, one next to a neighbour enlarged by ::before, and one that a
# layer covers, are not. Nor is one beside a focusable block or another field's label, or inside a
# clickable card; a focusable region around it, or its own label, is no neighbour.
run 1 --pages /spacing/ --viewports desktop,mobile
j "for(const P of r.pages){const g=i=>(P.failing.find(x=>x.selector.includes(i))||{}).spacing_exempt;if(g('#alone')!==true||g('#t1')!==false||g('#t2')!==false||g('#bynear')!==false||g('#bybig')!==false||g('#covered')!==false||g('#bytab')!==false||g('#bylabel')!==false||g('#incard')!==false||g('#inregion')!==true||g('#own')!==true){console.log(JSON.stringify(P.failing));process.exit(1)}}" \
  || fail "spacing_exempt does not follow the WCAG 2.5.8 spacing exception"
grep -Fq '6 of them exempt by spacing' "$tmp/err" || fail "stderr does not count the exempt controls"
grep -Fq 'spacing_exempt: false' "$a" || fail "$a does not say which failing entries to report"

# 13. --not-found measures a page that answers 404, and refuses one that does not.
run 1 --not-found /lost/ --viewports desktop
j "if(r.pages[0].error||!r.pages[0].failing.some(x=>/#lost/.test(x.selector))){console.log(JSON.stringify(r.pages[0]));process.exit(1)}" || fail "--not-found did not measure the 404 page"
run 2 --not-found /smooth/ --viewports desktop
j "if(!/expected 404/.test(r.pages[0].error))process.exit(1)" || fail "--not-found accepted a page that answers 200"
# A page named in both lists, or twice in one, is measured once: the counts go into the report.
run 1 --pages /lost/,/lost/ --not-found /lost/ --viewports desktop
j "if(r.pages.length!==1||r.pages[0].error){console.log(r.pages.length,r.pages[0].error);process.exit(1)}" || fail "a page named twice was measured twice"

# 14. A stylesheet that a script adds after load, and that takes a second to arrive: until it is
# applied the search panel it hides covers every control. The tool waits for it, up to a limit,
# and a sheet that never arrives is reported, not passed over.
run 0 --pages /late/ --viewports desktop,mobile
j "for(const P of r.pages){if(P.blocked_by.length||P.failing.length||P.unmeasured.length||P.rescued.length!==12){console.log(JSON.stringify(P));process.exit(1)}}" \
  || fail "the page was probed before a late stylesheet was applied"
run 2 --pages /hung/ --viewports desktop
j "if(!r.pages[0].unmeasured.some(u=>/stylesheet/.test(u.reason))){console.log(JSON.stringify(r.pages[0]));process.exit(1)}" \
  || fail "a stylesheet that never arrived was not reported"

[ -x "$tool" ] || fail "$tool is not executable"
echo PASS
