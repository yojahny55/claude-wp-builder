#!/usr/bin/env bash
# No audit check read the DNS of the domain the site sends mail from, so a form or a store with
# a correct sender passed while its messages went to spam. SEC-050 measures it with
# bin/mail-dns.mjs. This pins the contract in the security agent, and the rules against a table
# of answers, with no network: what counts as a missing record (ENOTFOUND and ENODATA, nothing
# else), as a broken one, and as not measured, and the exit code of each.
set -euo pipefail
. "$(dirname "$0")/../lib/assert.sh"
cd "$(dirname "$0")/../.." || exit 1

tool=bin/mail-dns.mjs
sec=agents/wp-audit-security.md
ref=skills/wp-audit-standards/references/sec-procedures-mail-dns.md
[ -x "$tool" ] || fail "$tool is missing or not executable"
need_token "$sec" '| SEC-050 |' "SEC-050 is not tabulated in $sec, so no run executes it"
need_token "$sec" 'references/sec-procedures-mail-dns.md' "$sec does not send SEC-050 to its procedure"
need_token skills/wp-audit-run/references/dispatch.md 'SEC-050' "the dispatch does not name SEC-050 as an owned surface"
need_token "$ref" 'bin/mail-dns.mjs' "$ref does not run the probe"
need_token "$ref" 'scripts/list-mail-senders.php' "$ref does not list the senders with the script that applies the SMTP plugins' rules"
need_token "$ref" 'sort its list in `with` instead of `senders`' "$ref does not read what a switched-off SMTP plugin sends in production"
need_token "$ref" 'only when no sender gave a `PASS` or a `FAIL`' "$ref lets SEC-050 be UNMEASURED beside a sender that failed"
need_token "$ref" 'gets no row of its own when another domain was measured' "$ref does not say where the local sender goes beside a real result"
need_token "$ref" 'STORE-008 already reports it' "$ref lets SEC-050 repeat the store's sender finding"
need_token "$ref" 'It is not a missing record' "$ref lets a failed lookup read as a missing record"
need_token "$ref" 'Never change a DNS' "$ref lost the rule that DNS is never changed"
need_token "$ref" '`Fix: manual`' "$ref lost Fix: manual"

require_tool php
php tests/checks/lib/mail-senders-behavior.php || fail "list-mail-senders.php names the wrong sender (above)"

require_tool node
node --input-type=module - <<'JS' || fail "the SPF, DMARC and DKIM rules (above)"
import { checkDomain, dmarcNames, isLocalDomain, senderDomain } from './bin/lib/mail-dns.mjs';
import { classifyUnmeasured } from './bin/lib/audit-schema.mjs';
let bad = 0;
const eq = (what, got, want) => { if (got !== want) { bad++; console.log(`${what}: got ${got}, want ${want}`); } };

for (const [input, want] of [['example.com', 'example.com'], ['Shop@Example.com', 'example.com'], ['A shop <a@b.example.com> ', 'b.example.com'],
  ['example.com.', 'example.com'], ['münchen.example', 'xn--mnchen-3ya.example'], ['[your-email]', null], ['', null], ['a@', null], ['exa mple.com', null], ['-x.com', null]]) eq(`senderDomain(${input})`, senderDomain(input), want);
for (const [d, want] of [['localhost', true], ['shop.local', true], ['shop.test', true], ['shop.local.com', true], ['shop.ddev.site', true], ['shop.lndo.site', true], ['10.0.0.1', true], ['intranet', true],
  ['notlocal.com', false], ['mylocal.com', false], ['test.com', false]]) eq(`isLocalDomain(${d})`, isLocalDomain(d), want);
eq('parents', dmarcNames('a.b.example.com').join(), 'a.b.example.com,b.example.com,example.com');
eq('no parent above two labels', dmarcNames('example.com').join(), 'example.com');

// zone: name -> array of TXT strings, or an error code. A name that is absent answers ENODATA.
const run = async (zone, o = {}, domain = 'shop.com') => {
  const asked = [];
  const r = await checkDomain(domain, { ...o, resolveTxt: async (name) => {
    asked.push(name);
    const a = zone[name] ?? 'ENODATA';
    if (typeof a === 'string') throw Object.assign(new Error(a), { code: a });
    return a.map((s) => (Array.isArray(s) ? s : [s]));
  } });
  return { ...r, asked };
};
const SPF = 'v=spf1 include:x.net ~all', DMARC = 'v=DMARC1; p=quarantine';
const good = { 'shop.com': ['other=1', SPF], '_dmarc.shop.com': [DMARC] };
const is = async (what, zone, want, o, domain) => {
  const r = await run(zone, o, domain);
  eq(what, [r.spf.status, r.dmarc.status, r.dkim.status, r.verdict.status].join(' '), want);
  if (r.verdict.status === 'UNMEASURED' && !classifyUnmeasured(r.verdict.reason)) { bad++; console.log(`${what}: Step 6.8 does not accept the reason: ${r.verdict.reason}`); }
  return r;
};
await is('both records', good, 'pass pass unmeasured PASS');
await is('a record in chunks', { ...good, 'shop.com': [['v=spf1 inclu', 'de:x.net -all']] }, 'pass pass unmeasured PASS');
await is('nothing published', {}, 'fail fail unmeasured FAIL');
await is('no such domain', { 'shop.com': 'ENOTFOUND', '_dmarc.shop.com': 'ENOTFOUND' }, 'fail fail unmeasured FAIL');
for (const code of ['ETIMEOUT', 'ESERVFAIL', 'EREFUSED', 'ECONNREFUSED', 'ECANCELLED']) {
  await is(`${code} on both`, { 'shop.com': code, '_dmarc.shop.com': code }, 'unmeasured unmeasured unmeasured UNMEASURED');
}
await is('one failure beside a failed lookup', { 'shop.com': 'ETIMEOUT' }, 'unmeasured fail unmeasured FAIL');
await is('one pass beside a failed lookup', { ...good, 'shop.com': 'ETIMEOUT' }, 'unmeasured pass unmeasured UNMEASURED');

const spf = async (what, records, want) => { const r = await run({ ...good, 'shop.com': records }); eq(what, r.spf.status, want); return r.spf; };
await spf('two SPF records', [SPF, 'v=spf1 -all'], 'fail');
await spf('+all', ['v=spf1 mx +all'], 'fail');
await spf('a bare all is +all', ['v=spf1 mx all'], 'fail');
await spf('another version', ['v=spf10 -all'], 'fail');
await spf('an include that ends in all', ['v=spf1 include:all.x.net include:install -all'], 'pass');
if (!(await spf('?all', ['v=spf1 mx ?all'], 'pass')).note) { bad++; console.log('?all passes with no note'); }
// redirect= hands the policy to another record, so the result is that record's.
const redirect = async (what, to, zone, want, says) => {
  const r = await run({ ...good, 'shop.com': [`v=spf1 redirect=${to}`], ...zone });
  eq(`redirect, ${what}`, r.spf.status, want);
  if (says && !JSON.stringify(r.spf).includes(says)) { bad++; console.log(`redirect, ${what}: does not say "${says}": ${JSON.stringify(r.spf)}`); }
  if (want === 'unmeasured' && !classifyUnmeasured(r.verdict.reason)) { bad++; console.log(`redirect, ${what}: Step 6.8 does not accept ${r.verdict.reason}`); }
};
await redirect('to a good record', '_spf.x.net', { '_spf.x.net': ['v=spf1 ip4:192.0.2.1 -all'] }, 'pass', '-> v=spf1 ip4:192.0.2.1 -all');
await redirect('to a name with no record', '_spf.x.net', {}, 'fail', '_spf.x.net has no SPF record');
await redirect('to +all', '_spf.x.net', { '_spf.x.net': ['v=spf1 +all'] }, 'fail', 'authorises every server');
await redirect('to ?all', '_spf.x.net', { '_spf.x.net': ['v=spf1 ?all'] }, 'pass', 'neutral');
await redirect('to a name that did not answer', '_spf.x.net', { '_spf.x.net': 'ETIMEOUT' }, 'unmeasured');
await redirect('twice removed', 'a.net', { 'a.net': ['v=spf1 redirect=b.net'], 'b.net': ['v=spf1 -all'] }, 'pass', 'b.net');
await redirect('to itself', 'a.net', { 'a.net': ['v=spf1 redirect=shop.com'] }, 'fail', 'loop');
await redirect('to a macro', '%{d}._spf.x.net', {}, 'unmeasured');
await redirect('to nothing', '', {}, 'fail', 'not a domain');
await redirect('two of them', 'a.net redirect=b.net', {}, 'fail', 'more than one');
const ignored = await run({ ...good, 'shop.com': ['v=spf1 mx -all redirect=_spf.x.net'] });
eq('redirect= beside an all is not followed', `${ignored.spf.status} ${ignored.asked.includes('_spf.x.net')}`, 'pass false');

const dmarc = async (what, zone, want, domain) => { const r = await run(zone, {}, domain); eq(what, r.dmarc.status, want); return r.dmarc; };
const none = await dmarc('p=none', { '_dmarc.shop.com': ['v=DMARC1; p=none; rua=mailto:a@shop.com'] }, 'pass');
eq('p=none is said', /only monitors/.test(none.note), true);
await dmarc('two DMARC records', { '_dmarc.shop.com': [DMARC, DMARC] }, 'fail');
await dmarc('no policy', { '_dmarc.shop.com': ['v=DMARC1; rua=mailto:a@shop.com'] }, 'fail');
await dmarc('another TXT at the name', { '_dmarc.shop.com': ['hello'] }, 'fail');
const sub = { '_dmarc.shop.com': ['v=DMARC1; p=reject; sp=none'] };
const inherited = await dmarc('a parent record', sub, 'pass', 'news.shop.com');
eq('the parent subdomain policy', `${inherited.policy} ${inherited.found_at}`, 'none shop.com');
await dmarc('a nearer name that did not answer', { ...sub, '_dmarc.news.shop.com': 'ETIMEOUT' }, 'unmeasured', 'news.shop.com');

const key = 's1._domainkey.shop.com', o = { selector: 's1' };
await is('a DKIM key', { ...good, [key]: ['v=DKIM1; k=rsa; p=MIGf'] }, 'pass pass pass PASS', o);
await is('no DKIM key', good, 'pass pass fail FAIL', o);
await is('a revoked key', { ...good, [key]: ['v=DKIM1; p='] }, 'pass pass fail FAIL', o);
await is('a DKIM lookup that failed', { ...good, [key]: 'ESERVFAIL' }, 'pass pass unmeasured UNMEASURED', o);
eq('no selector, no DKIM query', (await run(good)).asked.some((n) => n.includes('_domainkey')), false);
const local = await is('a development domain', {}, 'unmeasured unmeasured unmeasured UNMEASURED', o, 'shop.local.com');
eq('a development domain is not looked up', local.asked.length, 0);
process.exit(bad ? 1 : 0);
JS

# The tool itself, with the resolver replaced before it loads: no query leaves the machine.
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/dns.mjs" <<'JS'
import { Resolver } from 'node:dns/promises';
Resolver.prototype.resolveTxt = async (name) => {
  const zone = { 'good.com': [['v=spf1 -all']], '_dmarc.good.com': [['v=DMARC1; p=reject']], 'bare.com': 'ENODATA', '_dmarc.bare.com': 'ENODATA' };
  const a = zone[name] ?? 'ETIMEOUT';
  if (typeof a === 'string') throw Object.assign(new Error(a), { code: a });
  return a;
};
JS
code() { local rc=0; node --import "file://$tmp/dns.mjs" "$tool" "$@" >"$tmp/out" 2>"$tmp/err" || rc=$?; echo "$rc"; }
[ "$(code)" = 64 ] || fail "no argument is not usage (64)"
[ "$(code '[your-email]')" = 64 ] || fail "a mail tag is accepted as a domain"
[ "$(code a.test b.test)" = 64 ] || fail "two domains are accepted, and only one is read"
[ "$(code a.test --selector)" = 64 ] || fail "--selector with no value is accepted"
[ "$(code a.test --server resolver.example)" = 64 ] || fail "--server takes something that is not an IP address"
[ "$(code a@good.com)" = 0 ] || fail "a domain with both records does not exit 0"
need_token "$tmp/out" 'DKIM  unmeasured' "the text report does not say that DKIM was not measured"
[ "$(code bare.com)" = 1 ] || fail "a domain with no records does not exit 1"
[ "$(code silent.com)" = 2 ] || fail "a resolver that does not answer does not exit 2"
[ "$(code 'Site <a@shop.test>')" = 2 ] || fail "a development domain does not exit 2"
[ "$(code a@shop.test --json)" = 2 ] || fail "--json changes the exit code"
node -e 'const r=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"));if(r.domain!=="shop.test"||r.verdict.check!=="SEC-050"||r.verdict.status!=="UNMEASURED")process.exit(1)' "$tmp/out" \
  || fail "--json does not print the report with its verdict"
echo PASS
