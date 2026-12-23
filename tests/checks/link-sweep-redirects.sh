#!/usr/bin/env bash
# link-sweep.mjs said only that a link "redirects" and where it ended. A two-step chain, a hop
# that drops https for http and a temporary 302 left in place of a 301 all read the same, so a
# migration could not be checked from the report. --report-redirects lists every hop and flags
# them. This check runs it against local http and https fixtures, and asserts the two things an
# opt-in report must not do: change the default output, or send one more request.
set -euo pipefail
. "$(dirname "$0")/../lib/assert.sh"
require_tool node curl openssl
cd "$(dirname "$0")/../.."
tool=bin/link-sweep.mjs

tmp=$(mktemp -d)
srv=""
trap '[ -n "$srv" ] && kill "$srv" 2>/dev/null; rm -rf "$tmp"' EXIT
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=localhost \
  -keyout "$tmp/key.pem" -out "$tmp/cert.pem" 2>/dev/null || fail "could not make a test certificate"

cat >"$tmp/server.mjs" <<'EOF'
import http from 'node:http';
import https from 'node:https';
import { readFileSync } from 'node:fs';
let hits = 0;
const at = (s, p) => `${s === tls ? 'https' : 'http'}://127.0.0.1:${s.address().port}${p}`;
const handler = (req, res) => {
  const go = (code, location) => { res.writeHead(code, { location }); res.end(); };
  const p = req.url;
  if (p === '/__hits') { res.end(String(hits)); return; }
  hits++;
  if (p === '/ok/') { res.writeHead(200); res.end(); return; }
  if (p === '/one/') return go(301, '/ok/');
  if (p === '/temp/') return go(302, '/ok/');
  if (p === '/two/') return go(301, '/one/');
  if (p === '/dead/') return go(301, '/gone/');
  if (p === '/loop/a') return go(301, '/loop/b');
  if (p === '/loop/b') return go(301, '/loop/a');
  if (p === '/to-origin/') return go(301, `http://localhost:${plain.address().port}/ok/`);
  if (p === '/down/') return go(301, at(plain, '/ok/'));
  if (p === '/bounce/') return go(301, at(plain, '/up/'));
  if (p === '/up/') return go(301, at(tls, '/ok/'));
  if (p === '/badloc/') return go(301, 'http://[bad');
  if (p === '/nohead/') return req.method === 'HEAD' ? go(302, '/refuse/') : go(301, '/ok/');
  if (p === '/refuse/') { res.writeHead(405); res.end(); return; }
  const c = /^\/chain\/(\d+)$/.exec(p);
  if (c) return go(301, `/chain/${Number(c[1]) + 1}`);
  res.writeHead(404); res.end();
};
const plain = http.createServer(handler);
const tls = https.createServer({ key: readFileSync(process.argv[2]), cert: readFileSync(process.argv[3]) }, handler);
plain.listen(0, '127.0.0.1', () => tls.listen(0, '127.0.0.1', () => console.log(plain.address().port, tls.address().port)));
EOF
node "$tmp/server.mjs" "$tmp/key.pem" "$tmp/cert.pem" >"$tmp/ports" &
srv=$!
for _ in $(seq 50); do [ -s "$tmp/ports" ] && break; sleep 0.1; done
read -r port tport <"$tmp/ports" || fail "fixture server did not start"
site="http://127.0.0.1:$port"
hits() { curl -s "$site/__hits"; }

printf '%s\t/page/\n' /ok/ /one/ /temp/ /two/ /dead/ /loop/a /to-origin/ /badloc/ /nohead/ /chain/0 /gone/ >"$tmp/urls"
sweep() { node "$tool" --site "$site" --urls "$tmp/urls" --clone-origin localhost --concurrency 1 --budget 60 "$@"; }

h0=$(hits); sweep >"$tmp/plain.json"
h1=$(hits); sweep --report-redirects >"$tmp/report.json" || fail "--report-redirects is not accepted"
h2=$(hits)
[ "$h1" -gt "$h0" ] || fail "the fixture counted no requests"
[ $((h1 - h0)) = $((h2 - h1)) ] || fail "--report-redirects sent $((h2 - h1)) requests; without it the sweep sends $((h1 - h0))"

node - "$tmp/plain.json" "$tmp/report.json" "$site" <<'JS' || fail "the redirect report is wrong"
const { readFileSync } = require('node:fs');
const assert = require('node:assert');
const [, , a, b, site] = process.argv;
const plain = JSON.parse(readFileSync(a)), rep = JSON.parse(readFileSync(b));
// Opt-in: nothing of the report in the default output, and nothing else moved in the report's.
assert(!('redirects' in plain) && !('redirects' in plain.summary), 'the default output carries the report');
assert.deepStrictEqual(rep.results, plain.results, 'the report changed the results');
const { redirects: counts, ...rest } = rep.summary;
assert.deepStrictEqual(rest, plain.summary, 'the report changed the summary');

const row = (p) => rep.redirects.find((r) => r.url === site + p);
const is = (p, flags, statuses) => {
  const r = row(p);
  assert(r, `${p} is missing from the report`);
  assert.deepStrictEqual(r.flags, flags, `${p} flags`);
  assert.deepStrictEqual(r.hops.map((h) => h.status), statuses, `${p} hops`);
  return r;
};
assert(!row('/ok/') && !row('/gone/'), 'a link that never redirected is in the report');
const one = is('/one/', [], [301]);
assert.deepStrictEqual(one.hops, [{ status: 301, from: `${site}/one/`, to: `${site}/ok/` }]);
assert.strictEqual(one.final, `${site}/ok/`);
assert.strictEqual(one.final_status, 200);
assert.deepStrictEqual(one.pages, [`${site}/page/`]);
is('/temp/', ['temporary'], [302]);
is('/two/', ['chain'], [301, 301]);
assert.strictEqual(is('/dead/', ['dead-target'], [301]).final_status, 404);
const loop = is('/loop/a', ['chain', 'loop'], [301, 301]);
assert.strictEqual(loop.hops[1].to, `${site}/loop/a`);
assert.strictEqual(loop.final, null);
// A refused hop is listed, so the reader sees where the chain was going; it was not requested.
const origin = is('/to-origin/', ['unfinished'], [301]);
assert(origin.hops[0].to.startsWith('http://localhost:') && origin.final === null && /follow-clone-origin/.test(origin.reason));
assert.strictEqual(is('/badloc/', ['unfinished'], [301]).hops[0].to, 'http://[bad');
is('/chain/0', ['chain', 'unfinished'], [301, 301, 301, 301, 301, 301]);
// HEAD refused at the end of its own chain: the GET answers for the link, so only its hops count.
is('/nohead/', [], [301]);
assert.deepStrictEqual(counts, { links: 9, chain: 3, loop: 1, downgrade: 0, temporary: 1, 'dead-target': 1, unfinished: 3 });
JS

# https dropped for http, at the end of a chain or in the middle of one that comes back.
printf '/down/\n/bounce/\n/one/\n' >"$tmp/tls"
node "$tool" --site "https://127.0.0.1:$tport" --urls "$tmp/tls" --insecure --report-redirects --budget 30 \
  >"$tmp/tls.json" 2>/dev/null
node - "$tmp/tls.json" <<'JS' || fail "an https to http hop is not flagged as a downgrade"
const assert = require('node:assert');
const d = JSON.parse(require('node:fs').readFileSync(process.argv[2]));
const flags = Object.fromEntries(d.redirects.map((r) => [new URL(r.url).pathname, r.flags]));
assert.deepStrictEqual(flags, { '/down/': ['downgrade'], '/bounce/': ['chain', 'downgrade'], '/one/': [] });
JS

# The rule an agent reads: the flag exists, and what it is for.
need_token skills/wp-audit-standards/SKILL.md '--report-redirects'
need_token skills/wp-audit-seo-standards/references/woocommerce-seo.md '--report-redirects'
need_token docs/known-ceilings.md '--report-redirects'

echo PASS
