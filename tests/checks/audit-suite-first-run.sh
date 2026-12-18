#!/usr/bin/env bash
# The first run of the browser suite against a real site went wrong in three ways, each
# asserted here as behavior (fake npm / npx / curl on PATH, a local node server for the pages):
#   - `npm ci` ran although `npm root -g` already held every package the template lists;
#   - audit.config.js kept its placeholder selectors (a logo link pointing at example.com) and the
#     suite ran with them, so every page reported "no link to home"; and every failing criterion
#     was retried once, doubling the time of a run;
#   - against a slow production host every page timed out at the template's 90 s, third parties
#     were not blocked, and nothing said which flags to change.
set -euo pipefail
cd "$(dirname "$0")/../.."
. tests/lib/assert.sh
require_tool node

real_curl="$(command -v curl || true)"; [ -n "$real_curl" ] || skip "curl not installed"
runner="$PWD/bin/audit-suite.sh"
suite="$PWD/templates/audit-suite"
detect="$PWD/bin/lib/detect-selectors.mjs"
tmp="$(mktemp -d)"
srv=""
trap '[ -z "$srv" ] || kill "$srv" 2>/dev/null || true; rm -rf "$tmp"' EXIT

# ---------------------------------------------------------------------------
# 0. The wording the docs and the scripts rely on
# ---------------------------------------------------------------------------
need_token bin/audit-suite.sh 'npm root -g' "the runner does not look at the global packages"
need_token bin/audit-suite.sh '--allow-placeholder-selectors' "the runner has no way to run with placeholder selectors on purpose"
need_token bin/audit-suite.sh 'detect-selectors.mjs' "the runner never fits the selectors"
need_token bin/audit-suite.sh 'WP_AUDIT_SLOW_TTFB_MS' "the slow-host threshold is not configurable"
need_token templates/audit-suite/playwright.guard.config.js 'retries: 0' "an audit criterion that fails is retried"
for d in skills/wp-audit-run/references/browser-suite.md templates/audit-suite/README.md; do
  for t in '--retries' '--allow-placeholder-selectors' 'npm root -g' '--block-third-party'; do
    need_token "$d" "$t" "$d does not document $t"
  done
done

# ---------------------------------------------------------------------------
# Fakes
# ---------------------------------------------------------------------------
fake="$tmp/fakebin"; mkdir -p "$fake" "$tmp/home" "$tmp/browsers"
printf '#!/bin/sh\nexit 0\n' > "$fake/chromium"
cat > "$fake/npm" <<'SH'
#!/bin/sh
case "$1" in
  root) echo "${FAKE_GLOBAL:-}"; exit 0 ;;
  ci) echo "ci" >> "$CALLS"; mkdir -p node_modules; exit 0 ;;
  run)
    echo "run $3 ${*#run --silent $3 -- } block=$WP_AUDIT_BLOCK_THIRD_PARTY settle=$WP_AUDIT_SETTLE_MS" >> "$CALLS"
    if [ -n "${FAKE_ABORT:-}" ]; then mkdir -p results; echo '{"reason":"3 page timeouts in a row"}' > results/unmeasured.json; fi
    if [ -n "${FAKE_SLOWPAGE:-}" ]; then mkdir -p results; echo '[{"key":"k","page":"Home","project":"chromium","reason":"slow page: timed out after 180s while the host answered"}]' > results/unmeasured-pages.json; fi
    exit 0 ;;
esac
echo "npm $*" >> "$CALLS"; exit 0
SH
printf '#!/bin/sh\ncase "$*" in *"playwright --version"*) echo "Version 1.0.0"; exit 0 ;; esac\necho "npx $*" >> "$CALLS"\n' > "$fake/npx"
# curl is only asked for the home page's time to first byte, in seconds.
printf '#!/bin/sh\nprintf "%%s" "${FAKE_TTFB:-0.2}"\n' > "$fake/curl"
chmod +x "$fake"/*

# run_suite <cache-name> <args...>: a fresh scaffold, the fakes first on PATH. The global packages
# directory is $FAKE_GLOBAL; WP_AUDIT_SUITE_NODE_MODULES is only set through $NM (an ambient one is dropped).
run_suite() {
  local c="$1"; shift
  (cd "$tmp" && env -u WP_AUDIT_SUITE_NODE_MODULES ${NM:+WP_AUDIT_SUITE_NODE_MODULES="$NM"} PATH="$fake:$PATH" HOME="$tmp/home" PLAYWRIGHT_BROWSERS_PATH="$tmp/browsers" CALLS="$tmp/calls" \
    WP_AUDIT_SUITE_CACHE="$tmp/cache-$c" WP_BROWSER_CHROMIUM="$fake/chromium" WP_AUDIT_GATE_DIR="$tmp/gate" \
    WP_AUDIT_GATE_HELD="${HELD:-}" bash "$runner" "$@")
}

# ---------------------------------------------------------------------------
# A. `npm root -g` holding the packages replaces `npm ci`
# ---------------------------------------------------------------------------
g="$tmp/global"
node -e '
const fs = require("fs"), path = require("path");
const [root, pkg] = process.argv.slice(1);
const p = require(pkg);
for (const n of Object.keys({ ...p.dependencies, ...p.devDependencies })) {
  fs.mkdirSync(path.join(root, n), { recursive: true });
  fs.writeFileSync(path.join(root, n, "package.json"), "{}");
}
fs.mkdirSync(path.join(root, "@playwright/test/node_modules/playwright-core"), { recursive: true });
' "$g" "$suite/package.json"
export FAKE_GLOBAL="$g"
: > "$tmp/calls"
rc=0; run_suite a --url http://site.localhost/ --dir "$tmp/a" --allow-placeholder-selectors --only seo > "$tmp/out" 2>&1 || rc=$?
grep -Fq "using the packages in $g (npm root -g)" "$tmp/out" || { cat "$tmp/out"; fail "complete global packages were not used"; }
[ "$(grep -c '^ci$' "$tmp/calls")" = 0 ] || fail "npm ci ran although npm root -g holds every package"
[ "$(readlink "$tmp/a/node_modules")" = "$g" ] || fail "the suite's node_modules is not the global directory"

# The override keeps precedence over the global directory.
mkdir -p "$tmp/override"; : > "$tmp/calls"
NM="$tmp/override" run_suite b --url http://site.localhost/ --dir "$tmp/b" --allow-placeholder-selectors --only seo > "$tmp/out" 2>&1 || true
grep -Fq "(WP_AUDIT_SUITE_NODE_MODULES)" "$tmp/out" && [ "$(readlink "$tmp/b/node_modules")" = "$tmp/override" ] \
  || { cat "$tmp/out"; fail "WP_AUDIT_SUITE_NODE_MODULES lost its precedence over npm root -g"; }

# Incomplete globals: the old path, and the missing package is named.
rm -rf "$g/lighthouse"; : > "$tmp/calls"
rc=0; run_suite c --url http://site.localhost/ --dir "$tmp/c" --allow-placeholder-selectors --only seo > "$tmp/out" 2>&1 || rc=$?
grep -Fq 'missing: lighthouse' "$tmp/out" || { cat "$tmp/out"; fail "incomplete global packages did not name the missing one"; }
[ "$(grep -c '^ci$' "$tmp/calls")" = 1 ] || fail "incomplete global packages did not fall back to npm ci"

# A managed cache that already holds the install is used without looking at the globals.
key="$(cat "$suite/package.json" "$suite/package-lock.json" | cksum | awk '{print $1}')"
mkdir -p "$tmp/cache-d/$key/node_modules"; : > "$tmp/calls"
run_suite d --url http://site.localhost/ --dir "$tmp/d" --allow-placeholder-selectors --only seo > "$tmp/out" 2>&1 || true
[ "$(grep -c '^ci$' "$tmp/calls")" = 0 ] && ! grep -Fq 'npm root -g' "$tmp/out" || fail "an existing managed install was bypassed"
# Restore the complete global directory for the cases below.
mkdir -p "$g/lighthouse"; echo '{}' > "$g/lighthouse/package.json"

# ---------------------------------------------------------------------------
# B. Selectors fitted from the home page, or the run is refused
# ---------------------------------------------------------------------------
cat > "$tmp/home.html" <<'HTML'
<!doctype html><html><body>
<header class="site-header"><a href="/" rel="home" class="custom-logo-link"><img src="/logo.svg" alt="Shop"></a>
<nav><a href="/shop/" class="menu-link">Shop</a><a href="/cart/" class="button wc-forward">Cart</a></nav></header>
<main><a class="btn btn-primary" href="/x/">Go</a><button class="btn btn-primary">Buy</button><a class="plain" href="/y/">y</a></main>
<footer><a class="footer-button" href="/f/">f</a></footer></body></html>
HTML
cat > "$tmp/other.html" <<'HTML'
<!doctype html><html><body><div class="top"><span>no header, no home link</span></div><main><p>x</p></main></body></html>
HTML
cat > "$tmp/srv.js" <<'JS'
const http = require('http'), fs = require('fs');
const [page, hits] = process.argv.slice(2);
http.createServer((req, res) => {
  fs.appendFileSync(hits, req.url + '\n');
  res.setHeader('content-type', 'text/html'); res.end(fs.readFileSync(page));
}).listen(0, '127.0.0.1', function () { console.log(this.address().port); });
JS
start_server() {
  [ -z "$srv" ] || kill "$srv" 2>/dev/null || true
  : > "$tmp/hits"; : > "$tmp/port"
  node "$tmp/srv.js" "$1" "$tmp/hits" > "$tmp/port" &
  srv=$!
  for _ in $(seq 1 50); do [ -s "$tmp/port" ] && break; sleep 0.1; done
  [ -s "$tmp/port" ] || fail "the fixture server did not start"
  site="http://127.0.0.1:$(sed -n 1p "$tmp/port")/"
}

start_server "$tmp/home.html"
: > "$tmp/calls"
rc=0; run_suite e --url "$site" --dir "$tmp/e" --only seo > "$tmp/out" 2>&1 || rc=$?
cfg="$tmp/e/audit.config.js"
grep -Fq "detected logoLink: header a[rel=\"home\"]" "$tmp/out" || { cat "$tmp/out"; fail "the header home link was not detected from rel=home"; }
BASE_URL="$site" node -e '
const s = require(process.argv[1]).selectors;
const ok = (c, m) => { if (!c) { console.error(m, JSON.stringify(s)); process.exit(1); } };
ok(s.logoLink === "header a[rel=\"home\"]", "logoLink not written");
ok(!/example\.com/.test(s.logoLink), "placeholder survived");
for (const c of [".button", ".btn", ".btn-primary", "button", "[role=\"button\"]"]) ok(s.actionElements.includes(c), "missing " + c);
ok(!s.actionElements.includes("footer-button") && !s.actionElements.includes("menu-link") && !s.actionElements.includes(".plain"), "a class outside header/main buttons was picked");
' "$cfg" || fail "audit.config.js was not fitted as expected"
grep -Fq 'test:seo' "$tmp/calls" || fail "a fitted config did not go on to run the suite"
# A hand-fitted config costs no request and is not touched.
: > "$tmp/hits"; before="$(cksum < "$cfg")"
run_suite e --url "$site" --dir "$tmp/e" --only seo > "$tmp/out" 2>&1 || true
[ "$(cksum < "$cfg")" = "$before" ] || fail "a fitted config was rewritten on the next run"
[ ! -s "$tmp/hits" ] || fail "a fitted config still sent a request to the site"
# A selector the operator fitted stays, the other placeholder is still fitted.
node -e '
const fs = require("fs"); const f = process.argv[1];
fs.writeFileSync(f, fs.readFileSync(f, "utf8").replace(/logoLink: .*,/, "logoLink: \"#brand\","));
' "$cfg"
node -e '
const fs = require("fs"); const f = process.argv[1];
fs.writeFileSync(f, fs.readFileSync(f, "utf8").replace(/actionElements: .*,/, "actionElements: \"a.button, button, .btn, [role=\\\"button\\\"]\","));
' "$cfg"
run_suite e --url "$site" --dir "$tmp/e" --only seo > "$tmp/out" 2>&1 || true
grep -Fq 'logoLink: "#brand"' "$cfg" || grep -Fq "logoLink: '#brand'" "$cfg" || fail "a hand-fitted logoLink was overwritten"
grep -Fq 'detected actionElements' "$tmp/out" || fail "the template's actionElements was not refitted"

# A link to the home page without rel=home: the header link whose href is the home URL.
cat > "$tmp/href.html" <<'HTML'
<header><a class="brand" href="HOME"><img src="l.png"></a></header><main><input type="submit" class="wp-element-button"></main>
HTML
node --input-type=module - "$detect" "$tmp/href.html" <<'JS' || fail "detect() misread a header home link without rel=home"
import { readFileSync } from 'node:fs';
const { detect } = await import(`file://${process.argv[2]}`);
const html = readFileSync(process.argv[3], 'utf8').replace('HOME', 'https://shop.example/');
const d = detect(html, 'https://shop.example/');
if (d.logoLink !== 'header a.brand') { console.error(d); process.exit(1); }
if (!d.actionElements.includes('.wp-element-button')) { console.error(d); process.exit(1); }
if (detect('<div>nothing</div>', 'https://shop.example/').logoLink) { console.error('invented a link'); process.exit(1); }
JS

# A redirect to another host is never followed: the second server must see no request, from
# the selector fetch or from the first-byte sample (a real curl, the fake one is bypassed).
cat > "$tmp/redir.js" <<'JS'
const http = require('http'), fs = require('fs');
const [target, hits] = process.argv.slice(2);
http.createServer((req, res) => { fs.appendFileSync(hits, req.url + '\n'); res.statusCode = 301; res.setHeader('location', target); res.end(); })
  .listen(0, '127.0.0.1', function () { console.log(this.address().port); });
JS
start_server "$tmp/home.html"; other_site="$site"; cp "$tmp/hits" "$tmp/hits-other"; : > "$tmp/hits-other"
other_srv="$srv"; srv=""
node "$tmp/redir.js" "$other_site" "$tmp/hits-redir" > "$tmp/redir-port" & redir=$!
for _ in $(seq 1 50); do [ -s "$tmp/redir-port" ] && break; sleep 0.1; done
: > "$tmp/hits"; : > "$tmp/hits-redir"
mv "$fake/curl" "$tmp/fakecurl"; ln -s "$real_curl" "$fake/curl"
rc=0; run_suite r --url "http://127.0.0.1:$(sed -n 1p "$tmp/redir-port")/" --dir "$tmp/r" --only seo > "$tmp/out" 2>&1 || rc=$?
rm -f "$fake/curl"; mv "$tmp/fakecurl" "$fake/curl"
kill "$redir" "$other_srv" 2>/dev/null || true
[ "$rc" = 6 ] && grep -Fq 'redirects to another host' "$tmp/out" || { cat "$tmp/out"; fail "a redirect to another host was not refused (rc=$rc)"; }
[ ! -s "$tmp/hits" ] || fail "the redirect target received a request ($(cat "$tmp/hits"))"
[ -s "$tmp/hits-redir" ] || fail "the redirecting server was never asked"
grep -Fq 'no time-to-first-byte sample taken' "$tmp/out" || fail "the first-byte sample did not say it skipped a cross-host redirect"

# Detection fails: refused with exit 6, the keys named, nothing measured, the config untouched.
start_server "$tmp/other.html"
: > "$tmp/calls"
rc=0; run_suite f --url "$site" --dir "$tmp/f" --only seo > "$tmp/out" 2>&1 || rc=$?
[ "$rc" = 6 ] || { cat "$tmp/out"; fail "undetectable selectors exited $rc, not 6"; }
grep -Fq 'logoLink' "$tmp/out" && grep -Fq 'actionElements' "$tmp/out" || fail "the refusal does not name the keys to fit"
grep -Fq 'test:' "$tmp/calls" && fail "a run with placeholder selectors still measured"
grep -Fq 'example.com' "$tmp/f/audit.config.js" || fail "the config was rewritten although nothing was detected"
# The page is unreachable: same refusal.
kill "$srv"; wait "$srv" 2>/dev/null || true; srv=""
rc=0; run_suite g --url "$site" --dir "$tmp/g" --only seo > "$tmp/out" 2>&1 || rc=$?
[ "$rc" = 6 ] && grep -Fq 'could not read' "$tmp/out" || { cat "$tmp/out"; fail "an unreachable home page did not refuse the run (rc=$rc)"; }
# --allow-placeholder-selectors runs on, on purpose.
: > "$tmp/calls"
run_suite g --url "$site" --dir "$tmp/g" --only seo --allow-placeholder-selectors > "$tmp/out" 2>&1 || true
grep -Fq 'test:seo' "$tmp/calls" || fail "--allow-placeholder-selectors did not run the suite"

# ---------------------------------------------------------------------------
# C. Retries off, and defaults that adapt to a slow host
# ---------------------------------------------------------------------------
# No retry by default; --retries puts it back.
: > "$tmp/calls"
FAKE_TTFB=0.2 run_suite h --url http://site.localhost/ --dir "$tmp/h" --allow-placeholder-selectors --only seo > "$tmp/out" 2>&1 || true
grep -F 'run test:seo' "$tmp/calls" | grep >/dev/null -Fc -- '--retries' && fail "retries were passed by default"
: > "$tmp/calls"
FAKE_TTFB=0.2 run_suite h --url http://site.localhost/ --dir "$tmp/h" --allow-placeholder-selectors --only seo --retries 2 > "$tmp/out" 2>&1 || true
grep -Eq 'run test:seo .*--retries=2' "$tmp/calls" || fail "--retries did not reach the pass"
rc=0; FAKE_TTFB=0.2 run_suite h --url http://site.localhost/ --dir "$tmp/h" --retries x > "$tmp/out" 2>&1 || rc=$?
[ "$rc" = 1 ] || fail "--retries x was accepted"

# A production-like host (the gate already held: nothing is sent). Fast: the old defaults.
export HELD=audited.example.org
: > "$tmp/calls"
FAKE_TTFB=0.4 run_suite i --url https://audited.example.org/ --dir "$tmp/i" --allow-placeholder-selectors --only a11y --engines chromium > "$tmp/out" 2>&1 || true
grep -Fq 'slow host' "$tmp/out" && fail "a fast host was treated as slow"
grep -F 'run test:a11y' "$tmp/calls" | grep >/dev/null -Fc -- '--timeout' && fail "a fast host got a raised timeout"
grep -Fq 'block=0 settle=5000' "$tmp/calls" || { cat "$tmp/calls"; fail "a fast production host changed its defaults"; }

# Slow: timeout scaled by ttfb / 1.5 s (90 * 3.0 / 1.5 = 180), third parties blocked, settle 10.
: > "$tmp/calls"
FAKE_TTFB=3.0 run_suite j --url https://audited.example.org/ --dir "$tmp/j" --allow-placeholder-selectors --only a11y --engines chromium > "$tmp/out" 2>&1 || true
grep -Fq 'slow host' "$tmp/out" || { cat "$tmp/out"; fail "a 3 s first byte was not called slow"; }
grep -Eq 'run test:a11y .*--timeout=180000.* block=1 settle=10000' "$tmp/calls" || { cat "$tmp/calls"; fail "a slow host did not get timeout 180, blocking and settle 10"; }
# The cap.
: > "$tmp/calls"
FAKE_TTFB=20 run_suite j --url https://audited.example.org/ --dir "$tmp/j" --allow-placeholder-selectors --only a11y --engines chromium > "$tmp/out" 2>&1 || true
grep -Fq -- '--timeout=600000' "$tmp/calls" || fail "the raised timeout is not capped at 600 s"
# What the operator set is never replaced.
: > "$tmp/calls"
FAKE_TTFB=3.0 run_suite j --url https://audited.example.org/ --dir "$tmp/j" --allow-placeholder-selectors --only a11y --engines chromium \
  --timeout 120 --no-block-third-party --settle 3 > "$tmp/out" 2>&1 || true
grep -Eq 'run test:a11y .*--timeout=120000.* block=0 settle=3000' "$tmp/calls" || { cat "$tmp/calls"; fail "a slow host overrode a value the operator passed"; }
# The threshold is configurable.
: > "$tmp/calls"
WP_AUDIT_SLOW_TTFB_MS=5000 FAKE_TTFB=3.0 run_suite j --url https://audited.example.org/ --dir "$tmp/j" --allow-placeholder-selectors --only a11y --engines chromium > "$tmp/out" 2>&1 || true
grep -Fq 'slow host' "$tmp/out" && fail "WP_AUDIT_SLOW_TTFB_MS was ignored"

# The guard stops the run: the cause comes with the flags to try.
rc=0
FAKE_ABORT=1 FAKE_TTFB=0.4 run_suite k --url https://audited.example.org/ --dir "$tmp/k" --allow-placeholder-selectors --only a11y --engines chromium > "$tmp/out" 2>&1 || rc=$?
[ "$rc" = 2 ] || { cat "$tmp/out"; fail "an aborted run exited $rc, not 2"; }
grep -Fq 'hint: pages timed out at 90s' "$tmp/out" && grep -Fq -- '--block-third-party --timeout 180 --settle 10' "$tmp/out" \
  || { cat "$tmp/out"; fail "the abort did not suggest --block-third-party --timeout 180 --settle 10"; }
# A slow page that did not stop the run is explained too.
FAKE_SLOWPAGE=1 FAKE_TTFB=3.0 run_suite l --url https://audited.example.org/ --dir "$tmp/l" --allow-placeholder-selectors --only a11y --engines chromium > "$tmp/out" 2>&1 || true
grep -Fq 'hint: pages timed out at 180s' "$tmp/out" && grep -Fq -- '--timeout 360 --settle 10' "$tmp/out" && ! grep -Fq -- '--block-third-party --timeout' "$tmp/out" \
  || { cat "$tmp/out"; fail "slow pages did not get the hint, or it repeated a flag already in effect"; }

echo PASS
