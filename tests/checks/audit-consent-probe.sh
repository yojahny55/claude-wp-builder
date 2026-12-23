#!/usr/bin/env bash
# No audit check looked at what a page does before the visitor answers the cookie notice, so a
# site whose analytics and pixels loaded on the first request passed every category. SEC-047,
# SEC-048 and SEC-049 measure it with bin/consent-probe.mjs. This check pins the contract in the
# security agent, the classification and verdict rules without a browser, and the tool itself in
# a real Chromium against local fixtures: a tracker before the choice, one that waits, essential
# and non-essential storage, an unknown third party, a clean page and a machine with no browser.
set -euo pipefail
. "$(dirname "$0")/../lib/assert.sh"
cd "$(dirname "$0")/../.." || exit 1

tool=bin/consent-probe.mjs
lib=bin/lib/consent.mjs
data=bin/lib/trackers.json
sec=agents/wp-audit-security.md
ref=skills/wp-audit-standards/references/sec-procedures-consent.md
for f in "$tool" "$lib" "$data"; do [ -f "$f" ] || fail "$f missing"; done

# --- the contract in the prose ---------------------------------------------------------------
for id in SEC-047 SEC-048 SEC-049; do
  need_token "$sec" "| $id |" "$id is not tabulated in $sec, so no run executes it"
  need_token skills/wp-audit-run/references/dispatch.md "$id" "the dispatch does not name $id as an owned surface"
done
need_token "$ref" 'bin/consent-probe.mjs' "$ref does not run the probe"
need_token "$ref" 'bin/prod-gate.sh' "$ref probes production without the gate"
need_token "$ref" 'It never presses accept or reject' "$ref lost the rule that the probe presses nothing"
need_token "$ref" 'never says that the site complies' "$ref lets a finding read as a legal verdict"
need_token "$ref" '`Fix: manual`' "$ref lost Fix: manual"
need_token "$ref" 'only when the user agreed' "$ref lets --allow-trackers feed the client's analytics unasked"
if grep -E '\.(click|tap|press|check|fill)\(' "$tool" >/dev/null; then fail "$tool acts on the page: an accept or reject may be stored on the server"; fi

require_tool node

# --- classification and verdicts, no browser -------------------------------------------------
node --input-type=module - <<'JS' || fail "classification or verdict rules (above)"
import * as C from './bin/lib/consent.mjs';
import { classifyUnmeasured } from './bin/lib/audit-schema.mjs';
let bad = 0;
const eq = (what, got, want) => { if (got !== want) { bad++; console.log(`${what}: got ${got}, want ${want}`); } };
const site = 'https://www.example.com/';
const kind = (u, o) => C.classifyUrl(u, { site, ...o }).kind;
eq('own host', kind('https://example.com/a.js'), 'own');
eq('own subdomain', kind('https://cdn.example.com/a.js'), 'own');
eq('lookalike host', kind('https://notexample.com/a.js'), 'unknown');
eq('declared own host', kind('https://assets.example.net/a.js', { ownHosts: ['.example.net'] }), 'own');
eq('analytics', kind('https://region1.google-analytics.com/g/collect?v=2'), 'tracker');
eq('gtag', C.classifyUrl('https://www.googletagmanager.com/gtag/js?id=G-1', { site }).group, 'analytics');
eq('gtm', C.classifyUrl('https://www.googletagmanager.com/gtm.js?id=GTM-1', { site }).group, 'tag-manager');
eq('pixel path', kind('https://www.facebook.com/tr/?id=1'), 'tracker');
eq('same host, not the pixel', kind('https://www.facebook.com/plugins/page.php'), 'embed');
eq('maps', kind('https://www.google.com/maps/embed?pb=1'), 'embed');
eq('ads on google.com', kind('https://www.google.com/pagead/1p-user-list/1/'), 'tracker');
eq('fonts', C.classifyUrl('https://fonts.googleapis.com/css2?family=X', { site }).group, 'fonts');
eq('video', C.classifyUrl('https://www.youtube.com/embed/x', { site }).group, 'video');
eq('tag served by the site', kind('https://www.example.com/metrics/gtm.js?id=GTM-1'), 'tracker');
eq('own script named alike', kind('https://www.example.com/gtm.js'), 'own');
eq('unknown', kind('https://widget.example.org/w.js'), 'unknown');
eq('extra tracker', kind('https://widget.example.org/w.js', { trackerHosts: ['widget.example.org'] }), 'tracker');
eq('not a request', kind('data:text/plain,1'), 'own');
for (const [n, k] of [['_ga', 'non-essential'], ['_ga_ABC123', 'non-essential'], ['_gallery', 'unknown'], ['_fbp', 'non-essential'],
  ['sbjs_first', 'non-essential'], ['PHPSESSID', 'essential'], ['wordpress_logged_in_abc', 'essential'], ['pll_language', 'essential'],
  ['cmplz_banner-status', 'essential'], ['woocommerce_cart_hash', 'essential'], ['theme-mode', 'unknown']]) eq(`entry ${n}`, C.classifyEntry(n), k);
for (const [l, k] of [['Accept all', 'accept'], ['Accept only necessary', 'reject'], ['Reject', 'reject'], ['No acepto', 'reject'],
  ['Aceptar', 'accept'], ['Rechazar todas', 'reject'], ['Solo necesarias', 'reject'], ['Configurar', 'settings'], ['Tout refuser', 'reject'],
  ['Ablehnen', 'reject'], ['Continuer sans accepter', 'reject'], ['Nicht akzeptieren', 'reject'], ['Non accetto', 'reject'],
  ['Não aceito', 'reject'], ['Don’t allow', 'reject'], ['I do not agree', 'reject'], ['Ne pas accepter', 'reject'], ['Je n’accepte pas', 'reject'], ['Accept notifications', 'accept'],
  ['Nicht einverstanden', 'reject'], ['No estoy de acuerdo', 'reject'], ['Não concordo', 'reject'], ['No problem, accept', 'accept'], ['Why not? Accept', 'accept'], ['Pas de souci, j’accepte', 'accept'], ['Read more', null], ['OK', 'accept'], ['Bookings', null]]) eq(`label ${l}`, C.classifyLabel(l), k);

const page = (o) => ({ path: '/', requests: [], entries: [], declared: [], mechanisms: [], notice: null, ...o });
const v = (id, pages, o = {}) => C.verdicts(pages, { allowTrackers: false, ...o }).find((c) => c.check === id);
const tr = { kind: 'tracker', group: 'advertising', vendor: 'V', host: 'v.test', blocked: true };
const gtm = { ...tr, group: 'tag-manager' };
eq('clean 047', v('SEC-047', [page()]).status, 'PASS');
eq('clean 049', v('SEC-049', [page()]).status, 'N/A');
eq('tracker 047', v('SEC-047', [page({ requests: [tr] })]).severity, 'WARNING');
eq('embed 047', v('SEC-047', [page({ requests: [{ kind: 'embed', group: 'fonts', vendor: 'F', host: 'f.test' }] })]).severity, 'INFO');
eq('stopped tracker 048', v('SEC-048', [page({ requests: [tr] })]).status, 'UNMEASURED');
eq('let through 048', v('SEC-048', [page({ requests: [{ ...tr, blocked: false }] })], { allowTrackers: true }).status, 'PASS');
eq('no notice 049', v('SEC-049', [page({ requests: [tr] })]).severity, 'WARNING');
eq('tag manager stopped, no notice 049', v('SEC-049', [page({ requests: [gtm] })]).status, 'UNMEASURED');
eq('tag manager let through 049', v('SEC-049', [page({ requests: [{ ...gtm, blocked: false }] })], { allowTrackers: true }).status, 'FAIL');
eq('mechanism, nothing shown 049', v('SEC-049', [page({ declared: [tr], mechanisms: ['X'] })]).status, 'UNMEASURED');
const answered = page({ requests: [tr], notice: { accept: true, reject: true, controls: [{ label: 'Reject' }] } });
eq('a refusable notice 049', v('SEC-049', [answered]).status, 'PASS');
eq('a notice on one page only 049', v('SEC-049', [answered, page({ path: '/lp/', requests: [tr] })]).pages?.join(), '/lp/');
eq('a tag manager page beside it 049', v('SEC-049', [answered, page({ path: '/lp/', requests: [gtm] })]).status, 'UNMEASURED');
eq('a clean page beside it 049', v('SEC-049', [answered, page({ path: '/legal/' })]).status, 'PASS');
const dead = { path: '/x/', unmeasured: 'the page answered HTTP 404' };
eq('a pass over a page nobody read', v('SEC-047', [page(), dead]).status, 'UNMEASURED');
eq('a finding stands without the other page', v('SEC-047', [page({ requests: [tr] }), dead]).status, 'FAIL');
// Every reason that is not the operator's own mistake has to be one Step 6.8 accepts.
for (const c of [v('SEC-048', [page({ requests: [tr] })]), v('SEC-049', [page({ requests: [gtm] })]),
  v('SEC-049', [page({ declared: [tr], mechanisms: ['X'] })])]) if (!classifyUnmeasured(c.reason)) { bad++; console.log(`reason not accepted: ${c.reason}`); }
if (/compl(y|ies|iant)|illegal|gdpr|rgpd/i.test(JSON.stringify([page({ requests: [tr], entries: [{ name: '_ga', class: 'non-essential' }] })].flatMap((p) => C.verdicts([p], {}))))) { bad++; console.log('a verdict reads as a legal opinion'); }
process.exit(bad ? 1 : 0);
JS

# --- usage, the production guard, and no browser ----------------------------------------------
tmp=$(mktemp -d)
srv=""
trap '[ -n "$srv" ] && kill "$srv" 2>/dev/null; rm -rf "$tmp"' EXIT
d=$tmp # where one run leaves its stdout, stderr and report
code() { local rc=0; "$@" >"$d/stdout" 2>"$d/stderr" || rc=$?; echo "$rc"; }
[ "$(code node "$tool" --pages /)" = 64 ] || fail "a missing --site is not usage (64)"
[ "$(code node "$tool" --site http://127.0.0.1:1 --pages "$(printf '/%s/,' $(seq 11))")" = 64 ] || fail "more than 10 pages is accepted"
# 203.0.113.0/24 is documentation space: public by its text, so no lookup and no request.
[ "$(code env -u WP_AUDIT_GATE_HELD node "$tool" --site https://203.0.113.7 --pages /)" = 6 ] || fail "a public host was not refused outside the gate"
need_token "$tmp/stderr" 'prod-gate.sh' "the refusal does not say how to run it"
rc=$(code env WP_BROWSER_CHROMIUM=/nonexistent node "$tool" --site http://127.0.0.1:1 --pages / --out "$tmp/none.json")
[ "$rc" = 2 ] || fail "no browser exits $rc, want 2"
node -e 'const r=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"));if(r.checks.length!==3||r.checks.some(c=>c.status!=="UNMEASURED"||!c.reason))process.exit(1)' "$tmp/none.json" \
  || fail "without a browser the three checks are not UNMEASURED with a reason"

# --- the real thing ---------------------------------------------------------------------------
no_browser() {
  [ "${CHECKS_REQUIRE_BROWSER:-0}" = 1 ] && fail "CHECKS_REQUIRE_BROWSER=1 and $1"
  echo "PASS (static only -- the probe was NOT exercised in a browser: $1)"
  exit 0
}
node bin/lib/browsers.mjs chromium >/dev/null 2>&1 || no_browser "no existing Chromium"
if [ -z "${PLAYWRIGHT_CORE:-}" ] && ! node -e "import('playwright-core')" >/dev/null 2>&1; then no_browser "no playwright-core"; fi

: >"$tmp/log"
node tests/fixtures/consent-probe/server.mjs "$tmp/log" >"$tmp/port" &
srv=$!
for _ in $(seq 50); do [ -s "$tmp/port" ] && break; sleep 0.1; done
[ -s "$tmp/port" ] || fail "fixture server did not start"
site="http://127.0.0.1:$(cat "$tmp/port")"

# probe <pages> [flags...]: run, keep the report in $d/r.json, print the exit code.
probe() { local p=$1; shift; code node "$tool" --site "$site" --pages "$p" --settle 1 --tracker-hosts tracker.localhost --out "$d/r.json" "$@"; }
# judge <page> <exit> <047> <048> <049> <token> [flags...]: a status, or the severity of a FAIL,
# and a text the report must hold ('' for none).
judge() {
  local p=$1 rc=$2 w="$3 $4 $5" token=$6 got; shift 6
  got=$(probe "$p" "$@")
  [ "$got" = "$rc" ] || fail "$p exits $got, want $rc: $(cat "$d/stderr")"
  got=$(node -e 'const r=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"));console.log(r.checks.map(c=>c.status==="FAIL"?c.severity:c.status).join(" "))' "$d/r.json")
  [ "$got" = "$w" ] || fail "$p: SEC-047/048/049 are '$got', want '$w': $(cat "$d/r.json")"
  [ -z "$token" ] || need_token "$d/r.json" "$token" "$p: the report does not hold $token"
  # Values identify a visitor. Names are the evidence; a value or a query id never is.
  if grep -F 'SECRETVALUE' "$d/r.json" "$d/stdout" "$d/stderr" >/dev/null; then fail "$p: a stored value or a query id is in the report"; fi
}
# want: judge in the background, each run in its own directory, four browsers at a time.
n=0; pids=()
join() { local pid bad=0; for pid in ${pids[@]+"${pids[@]}"}; do wait "$pid" || bad=1; done; pids=(); [ "$bad" = 0 ] || exit 1; }
want() {
  n=$((n + 1)); mkdir "$tmp/run$n"
  ( trap - EXIT; d="$tmp/run$n"; judge "$@" ) &
  pids+=("$!")
  [ "${#pids[@]}" -lt 4 ] || join
}

want /clean/ 0 PASS PASS N/A ''
want /tracker/ 1 WARNING UNMEASURED WARNING ''
want /tag-manager/ 1 WARNING UNMEASURED UNMEASURED '"vendor": "Google Tag Manager"'
want /waits/ 0 PASS PASS PASS ''
want /waits-es/ 0 PASS PASS PASS ''
want /shadow-notice/ 0 PASS PASS PASS ''
want /accept-only/ 1 PASS PASS WARNING ''
want /settings-only/ 1 PASS PASS INFO ''
want /hidden-notice/ 0 PASS PASS UNMEASURED ''
want /no-notice/ 1 PASS PASS WARNING ''
want /essential/ 0 PASS PASS N/A PHPSESSID # HttpOnly: a script on the page cannot see it
want /storage/ 1 PASS WARNING WARNING ''
want /unknown-storage/ 1 PASS INFO N/A ''
want /unknown-host/ 1 INFO PASS N/A widget.localhost
want /first-move/ 1 WARNING UNMEASURED WARNING '"phase": "interaction"'
# Some notices take scrolling for an acceptance, so the wheel is not turned over one.
want /scroll-accepts/ 0 PASS PASS PASS '"scrolled": false'
want /hidden-frame/ 1 INFO WARNING WARNING amplitude_id_x
want /delayed/ 1 WARNING UNMEASURED WARNING '"phase": "interaction"'
# One page that did not answer keeps a pass from being claimed.
want /clean/,/gone/ 0 UNMEASURED UNMEASURED UNMEASURED ''
# A page that leaves for another host is not followed: from a clone that host is production.
want /moved/ 2 UNMEASURED UNMEASURED UNMEASURED 'another host'
want /forbidden/ 2 UNMEASURED UNMEASURED UNMEASURED ''
# Each page is a first visit: the cookie of one is not there on the next.
want /storage/,/clean/ 1 PASS WARNING WARNING ''
two=$tmp/run$n/r.json
# A stopped tracker is recorded and never reached: directly, by beacon on close, or by redirect.
want /local-tracker/ 1 WARNING UNMEASURED WARNING ''
want /redirected/ 1 WARNING UNMEASURED WARNING ''
want /redirected-path/ 1 WARNING UNMEASURED WARNING '"vendor": "Matomo"'
join
node -e 'const r=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"));if(r.pages[1].entries.length)process.exit(1)' "$two" \
  || fail "a cookie of one page was still there on the next: the context is shared"
grep -F 'widget.localhost /w.js' "$tmp/log" >/dev/null || fail "the fixture never served the unknown third party, so the log proves nothing"
if grep -E 'matomo|landing' "$tmp/log" >/dev/null; then fail "a redirect was followed to a tracker or to another host: $(grep -E 'matomo|landing' "$tmp/log")"; fi
if grep -F 'tracker.localhost' "$tmp/log" >/dev/null; then fail "a tracker request reached the network: $(grep -F tracker.localhost "$tmp/log")"; fi

want /local-tracker/ 1 WARNING WARNING WARNING _fbp --allow-trackers
join
grep -F 'tracker.localhost /t.js' "$tmp/log" >/dev/null || fail "--allow-trackers did not let the tracker load"

echo PASS
