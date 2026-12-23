#!/usr/bin/env bash
# "One focus indicator per element" was advice in wp-audit-a11y's A11Y-025/026 fix; no check
# measured it. On a full build a textarea showed two rings, its container's `:focus-within`
# one and its own outline, cleared with `outline: 0` and turned back on by a later
# `:focus-visible` that tied on specificity. An audit reported "not stacked" from three other
# fields. bin/focus-probe.mjs measures every visible field and lists which ones it measured.
# Fixture: the ways to stack, and the pairs that must NOT be reported (a glued ring, a two-tone
# ring, a transparent outline, an elevation shadow, an outline cut by overflow, a list that opens).
set -euo pipefail
cd "$(dirname "$0")/../.."
. tests/lib/assert.sh

tool=bin/focus-probe.mjs
a=agents/wp-audit-a11y.md
row=$(grep -F '| A11Y-075 |' "$a") || fail "$a has no A11Y-075 row"
case $row in *'bin/focus-probe.mjs'*) ;; *) fail "A11Y-075 does not run $tool" ;; esac
case $row in *'Claim only what `fields` lists'*) ;; *) fail "A11Y-075 lets a report claim fields nobody measured" ;; esac
case $row in *'UNMEASURED'*) ;; *) fail "A11Y-075 does not say what to do with unmeasured fields" ;; esac
need_token "$a" '.box__field:focus-visible { outline: none; }' "the A11Y-025/026 fix does not say to clear the outline on the state"

no_browser() {
  [ "${CHECKS_REQUIRE_BROWSER:-0}" = 1 ] && fail "CHECKS_REQUIRE_BROWSER=1 and $1"
  echo "PASS (static only -- the focus probe was NOT exercised in a browser: $1)"
  echo "  To run it for real: PLAYWRIGHT_CORE=\"\$(npm root -g)/@playwright/test/node_modules/playwright-core\" bash $0"
  exit 0
}
command -v node >/dev/null || no_browser "no node"

tmp=$(mktemp -d)
trap 'kill "${srv:-}" 2>/dev/null || true; rm -rf "$tmp"' EXIT
# Usage errors are 64 and need no browser.
for bad in "" "--site http://127.0.0.1:9" "--site nope --pages /" "--site http://127.0.0.1:9 --pages / --viewports 9" \
           "--site http://127.0.0.1:9 --pages / --storage-state $tmp/none.json" "--site http://127.0.0.1:9 --pages / --wat"; do
  rc=0
  # shellcheck disable=SC2086
  node "$tool" $bad >/dev/null 2>&1 || rc=$?
  [ "$rc" = 64 ] || fail "usage error exited $rc, not 64: $bad"
done

node bin/lib/browsers.mjs chromium >/dev/null 2>&1 || no_browser "no existing Chromium"
if [ -z "${PLAYWRIGHT_CORE:-}" ] && ! node -e "import('playwright-core')" >/dev/null 2>&1; then
  no_browser "no playwright-core"
fi

cat >"$tmp/server.mjs" <<'JS'
import http from 'node:http';
import { readFileSync } from 'node:fs';
const page = readFileSync(`${process.argv[2]}/index.html`);
const reveal = readFileSync(`${process.argv[2]}/reveal.html`);
const good = '<form><input id="only" style="outline:0"></form>';
const srv = http.createServer((q, r) => {
  const html = (body, code = 200) => { r.writeHead(code, { 'content-type': 'text/html' }); r.end(body); };
  if (q.url === '/') return html(page);
  if (q.url === '/reveal/') return html(reveal);
  if (q.url === '/empty/') return html('<p>no fields</p>');
  if (q.url === '/good/' || q.url === '/login/') return html(good);
  if (q.url === '/members/') {
    if (/in=1/.test(q.headers.cookie || '')) return html(good);
    r.writeHead(302, { location: '/login/' }); return r.end();
  }
  html('nope', 404);
});
srv.listen(0, '127.0.0.1', () => console.log(srv.address().port));
JS
node "$tmp/server.mjs" tests/fixtures/focus-probe >"$tmp/port" &
srv=$!
for _ in $(seq 50); do [ -s "$tmp/port" ] && break; sleep 0.1; done
[ -s "$tmp/port" ] || fail "fixture server did not start"
site="http://127.0.0.1:$(cat "$tmp/port")"
# run <expected exit> <args...>: runs the tool, leaves $tmp/r.json and $tmp/err
run() { want=$1; shift; rc=0; node "$tool" --site "$site" --out "$tmp/r.json" "$@" 2>"$tmp/err" || rc=$?
  [ "$rc" = "$want" ] || { cat "$tmp/err"; fail "expected exit $want, got $rc ($*)"; }; }
j() { node -e "const r=JSON.parse(require('fs').readFileSync('$tmp/r.json','utf8'));$1"; }

run 1 --pages / --viewports desktop,360
j '
const want = { stacked: 2, bordered: 2, pseudo: 2, black: 2, faded: 2, outer: 2, suggest: 1, wrapped: 1, glued: 1, twotone: 1, ghost: 1, lift: 1, cut: 1, none: 0 };
if (r.pages.length !== 2) { console.log("pages:", r.pages.length); process.exit(1); }
for (const p of r.pages) {
  const got = Object.fromEntries(p.fields.map((f) => [f.selector.split("#").pop(), f.indicators.length]));
  if (JSON.stringify(got) !== JSON.stringify(want)) { console.log(p.viewport, JSON.stringify(got)); process.exit(1); }
  const s = p.failing.find((f) => /#stacked$/.test(f.selector)).indicators;
  if (!s.some((i) => i.kind === "outline" && /#stacked$/.test(i.selector)) || !s.some((i) => i.kind === "box-shadow" && /span\.panel$/.test(i.selector))) { console.log(JSON.stringify(s)); process.exit(1); }
  const u = p.unmeasured.map((x) => x.selector).join("|");
  if (!/#inert/.test(u) || !/#closed/.test(u) || /#off/.test(u)) { console.log("unmeasured:", u); process.exit(1); }
}' || fail "the fixture's fields were not counted as they look"
grep -Fq 'UNMEASURED desktop / ' "$tmp/err" || fail "unmeasured fields are not named on stderr"

run 0 --pages /good/ --viewports desktop
# A field in a footer that a scroll animation reveals is measured, not called hidden.
run 1 --pages /reveal/ --viewports desktop
j 'if(r.pages[0].failing.length!==1)process.exit(1)' || fail "a field revealed on scroll was not measured"
# Nothing measured is not "no field shows two".
run 2 --pages /empty/ --viewports desktop
grep -Fq 'no field was measured' "$tmp/err" || fail "a run that measured nothing does not say so"
# A login form is not the page that was asked for, and a 404 is not a pass.
run 2 --pages /members/ --viewports desktop
grep -Fq 'redirected to /login/' "$tmp/err" || fail "a redirect to a login was not reported"
run 2 --pages /lost/ --viewports desktop
printf '{"cookies":[{"name":"in","value":"1","domain":"127.0.0.1","path":"/","expires":-1,"httpOnly":false,"secure":false,"sameSite":"Lax"}],"origins":[]}' >"$tmp/state.json"
run 0 --pages /members/ --viewports desktop --storage-state "$tmp/state.json"
j 'if(r.pages[0].fields.length!==1)process.exit(1)' || fail "--storage-state did not open the page behind the login"

echo PASS
