#!/usr/bin/env bash
# bin/ux-probe.mjs measured at a fixed 390 / 768 / 1440, so a project whose mobile target is
# 360 (or whose desktop is 1366) was measured at sizes nobody uses and its tap-target and
# line-length numbers did not describe the real layout. --viewports now takes widths and
# `name=WxH`; the default is unchanged, and the UX agent passes the flag when the project says
# which sizes it targets. Parsing is tested on the pure module, the flag through the CLI's
# usage errors (exit 2, before any browser is launched).
set -euo pipefail
. "$(dirname "$0")/../lib/assert.sh"
cd "$(dirname "$0")/../.." || exit 1
require_tool node
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cat >"$tmp/parse.mjs" <<'J'
const { parseViewports, DEFAULT_VIEWPORTS } = await import(`${process.env.ROOT}/bin/lib/viewports.mjs`);
const show = (spec) => { try { const r = parseViewports(spec); return r.names.map((n) => `${n}:${r.sizes[n].width}x${r.sizes[n].height}`).join(' '); } catch (e) { return `ERR ${e.message}`; } };
const want = (spec, expected) => { const got = show(spec); if (got !== expected) { console.log(`FAIL ${spec}: got "${got}", wanted "${expected}"`); process.exitCode = 1; } };
want('mobile,tablet,desktop', 'mobile:390x844 tablet:768x1024 desktop:1440x900');
want('360,1366', 'mobile:360x844 desktop:1366x900');
want('360x780,1366x768', 'mobile:360x780 desktop:1366x768');
want('mobile=360x780,desktop=1366x768', 'mobile:360x780 desktop:1366x768');
want('mobile=360', 'mobile:360x844');
want('tablet', 'tablet:768x1024');
want('820', 'tablet:820x1024');
want('kiosk=1080x1920', 'kiosk:1080x1920');
if (!show('constructor').startsWith('ERR')) { console.log('FAIL "constructor" was read as a built-in name'); process.exitCode = 1; }
want('constructor=360', 'constructor:360x844');
for (const bad of [',', '', 'phone', '360,375', '100', '5000', 'Mobile=360', '360x', 'mobile=abc']) {
  if (!show(bad).startsWith('ERR')) { console.log(`FAIL "${bad}" was accepted: ${show(bad)}`); process.exitCode = 1; }
}
if (!show('360,375').includes('already used')) { console.log('FAIL a duplicate class does not say how to name one'); process.exitCode = 1; }
if (DEFAULT_VIEWPORTS.mobile.width !== 390) process.exitCode = 1;
J
out=$(ROOT=$PWD node "$tmp/parse.mjs" 2>&1) || fail "viewport parsing: $out"
for bad in '--viewports 100' '--viewports 360,375' '--viewports phone'; do
  rc=0; node bin/ux-probe.mjs --site http://127.0.0.1:9 --pages / --out "$tmp/r.json" $bad >/dev/null 2>"$tmp/err" || rc=$?
  [ "$rc" = 2 ] || fail "$bad exited $rc, expected 2"
  grep -q 'viewport' "$tmp/err" || fail "$bad gave no viewport message"
done
[ ! -e "$tmp/ux-probe-state.json" ] || fail "a bad --viewports consumed a launch"
need_token agents/wp-audit-ux.md '--viewports' "the UX agent does not tell the probe a project's own viewport sizes"
need_token agents/wp-audit-ux.md '360' "the UX agent does not give the mobile-target example"
echo PASS
