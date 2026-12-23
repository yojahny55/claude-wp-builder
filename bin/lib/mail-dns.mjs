/**
 * mail-dns.mjs (library): what the DNS of a sending domain says about SPF, DMARC and DKIM.
 *
 * Nothing here opens a socket: the caller passes `resolveTxt(name)`, which answers like
 * node:dns/promises (an array of records, each an array of chunks, or a rejection with a
 * `code`). bin/mail-dns.mjs passes the real one, tests/checks/mail-dns.sh a table.
 *
 * The rule everything follows: only ENOTFOUND and ENODATA say that a record is not there. Any
 * other failure (timeout, SERVFAIL, refused) says nothing about the domain and is `unmeasured`.
 */
import { domainToASCII } from 'node:url';

const ABSENT = new Set(['ENOTFOUND', 'ENODATA']);
// Suffixes reserved for non-public use, as in bin/lib/local-host.sh, plus this plugin's own
// <slug>.local.com vhosts and the hosts DDEV and Lando give a site. A lookup there answers about somebody else's domain, or nobody's.
const LOCAL = /(^|\.)(localhost|local|test|internal|lan|home\.arpa|example|invalid|local\.com|ddev\.site|lndo\.site)$/;

/** The domain of `example.com`, `a@example.com` or `Name <a@example.com>`; null when there is none. */
export function senderDomain(input) {
  const text = String(input ?? '').trim();
  const angle = /<([^<>]*)>\s*$/.exec(text);
  const address = angle ? angle[1] : text;
  const domain = domainToASCII(address.slice(address.lastIndexOf('@') + 1).trim().replace(/\.$/, '')).toLowerCase();
  const label = '[a-z0-9_]([a-z0-9_-]{0,61}[a-z0-9])?';
  return domain.length <= 253 && new RegExp(`^${label}(\\.${label})*$`).test(domain) ? domain : null;
}

/** A domain whose public DNS says nothing about the site: a development host, an IP, a bare name. */
export const isLocalDomain = (domain) => LOCAL.test(domain) || !domain.includes('.') || /^[\d.]+$/.test(domain);

async function txt(resolveTxt, name) {
  try {
    return { records: (await resolveTxt(name)).map((chunks) => [].concat(chunks).join('')) };
  } catch (e) {
    if (ABSENT.has(e?.code)) return { records: [] };
    return { error: `the DNS lookup of ${name} failed (${e?.code || e?.message || e})` };
  }
}

const pass = (record, note) => ({ status: 'pass', record, ...(note && { note }) });
const fail = (message, record) => ({ status: 'fail', message, ...(record && { record }) });
const unmeasured = (reason) => ({ status: 'unmeasured', reason });

// RFC 7208 stops a receiver after ten lookups; a chain of redirects longer than that is an error.
const MAX_REDIRECTS = 10;

async function spf(domain, resolveTxt, chain = []) {
  const { records, error } = await txt(resolveTxt, domain);
  if (error) return unmeasured(error);
  const found = records.filter((r) => /^v=spf1( |$)/i.test(r));
  if (!found.length) return fail(`${domain} has no SPF record`);
  if (found.length > 1) return fail(`${domain} has ${found.length} SPF records; receivers treat more than one as an error, not as a sum`, found.join(' | '));
  const terms = found[0].toLowerCase().split(/\s+/).slice(1);
  // The first `all` decides, and with no qualifier it means +all.
  const all = terms.find((t) => /^[-+~?]?all$/.test(t));
  if (all === 'all' || all === '+all') return fail(`the SPF record of ${domain} ends in "${all}", which authorises every server`, found[0]);
  if (all === '?all') return pass(found[0], '"?all" is neutral: a server that is not listed is not marked as unauthorised');
  const redirects = terms.filter((t) => t.startsWith('redirect=')).map((t) => t.slice(9));
  if (!all && redirects.length) return spfRedirect(domain, found[0], redirects, resolveTxt, [...chain, domain]);
  if (!all) return pass(found[0], 'there is no "all" term: a server that is not listed is not marked as unauthorised');
  return pass(found[0]);
}

// With no `all`, `redirect=` hands the whole policy to another domain, and a receiver treats a
// target with no SPF record as an error: the record here is only as good as the one it names.
async function spfRedirect(domain, record, redirects, resolveTxt, chain) {
  if (redirects.length > 1) return fail(`the SPF record of ${domain} has ${redirects.length} redirect= terms; receivers treat more than one as an error`, record);
  if (redirects[0].includes('%')) return unmeasured(`the SPF record of ${domain} redirects to ${redirects[0]}, a macro that only the receiver's DNS lookup can expand`);
  const target = senderDomain(redirects[0]);
  if (!target) return fail(`the SPF record of ${domain} redirects to "${redirects[0]}", which is not a domain`, record);
  if (chain.includes(target) || chain.length > MAX_REDIRECTS) return fail(`the SPF record of ${domain} redirects in a loop (${[...chain, target].join(' -> ')})`, record);
  const next = await spf(target, resolveTxt, chain);
  const records = [record, next.record].filter(Boolean).join(' -> ');
  if (next.status === 'fail') return fail(`the SPF record of ${domain} redirects to ${target}: ${next.message}`, records);
  if (next.status === 'unmeasured') return next;
  return pass(records, [`the policy is the one of ${target}`, next.note].filter(Boolean).join('; '));
}

/** The names a receiver reads for DMARC: the domain, then each parent with at least two labels. */
export function dmarcNames(domain) {
  const labels = domain.split('.');
  return labels.slice(0, Math.max(1, labels.length - 1)).map((_, i) => labels.slice(i).join('.'));
}

async function dmarc(domain, resolveTxt) {
  for (const at of dmarcNames(domain)) {
    const { records, error } = await txt(resolveTxt, `_dmarc.${at}`);
    // An unread nearer name cannot be skipped: its record would win over the parent's.
    if (error) return unmeasured(error);
    const found = records.filter((r) => /^v=DMARC1\s*(;|$)/.test(r));
    if (!found.length) continue;
    if (found.length > 1) return fail(`_dmarc.${at} has ${found.length} DMARC records; receivers ignore all of them`, found.join(' | '));
    const tags = Object.fromEntries(found[0].split(';').slice(1).map((t) => t.split('=').map((s) => s.trim().toLowerCase())).filter((t) => t.length > 1));
    const inherited = at !== domain;
    const policy = (inherited && tags.sp) || tags.p;
    if (!/^(none|quarantine|reject)$/.test(policy ?? '')) return fail(`the DMARC record at _dmarc.${at} has no valid policy (p=)`, found[0]);
    const notes = [];
    if (inherited) notes.push(`inherited from ${at}`);
    if (policy === 'none') notes.push('p=none only monitors: a forged message is still delivered');
    return { ...pass(found[0], notes.join('; ')), policy, found_at: at };
  }
  return fail(`${domain} has no DMARC record, on the domain or on a parent`);
}

async function dkim(domain, selector, resolveTxt) {
  if (!selector) return unmeasured('the selector is not known: read it in the panel of the mail service, or in the DKIM-Signature header of a message the site sent');
  const name = `${selector}._domainkey.${domain}`;
  const { records, error } = await txt(resolveTxt, name);
  if (error) return unmeasured(error);
  const found = records.filter((r) => /(^|;)\s*p\s*=/.test(r));
  if (!found.length) return fail(`${name} has no DKIM key`);
  if (found.every((r) => /(^|;)\s*p\s*=\s*(;|$)/.test(r))) return fail(`the DKIM key at ${name} is revoked (empty p=)`, found[0]);
  return pass(found[0]);
}

/** The whole report for one domain. DKIM never decides the verdict unless a selector was given. */
export async function checkDomain(domain, { resolveTxt, selector } = {}) {
  let results;
  if (isLocalDomain(domain)) {
    const local = unmeasured(`${domain} is a development domain and was not looked up: needs the production sending domain`);
    results = { spf: local, dmarc: local, dkim: local };
  } else {
    const [s, d, k] = await Promise.all([spf(domain, resolveTxt), dmarc(domain, resolveTxt), dkim(domain, selector, resolveTxt)]);
    results = { spf: s, dmarc: d, dkim: k };
  }
  const asked = [results.spf, results.dmarc, ...(selector ? [results.dkim] : [])];
  const failed = asked.filter((r) => r.status === 'fail');
  const unread = asked.filter((r) => r.status === 'unmeasured');
  const verdict = { check: 'SEC-050', resource: `mail-domain:${domain}` };
  if (failed.length) Object.assign(verdict, { status: 'FAIL', severity: 'WARNING', message: failed.map((r) => r.message).join('; ') });
  else if (unread.length) Object.assign(verdict, { status: 'UNMEASURED', reason: [...new Set(unread.map((r) => r.reason))].join('; ') });
  else Object.assign(verdict, { status: 'PASS', message: `${domain} publishes SPF and DMARC${selector ? ' and the DKIM key' : '; DKIM was not measured (no selector)'}` });
  return { domain, ...(selector && { selector }), ...results, verdict };
}
