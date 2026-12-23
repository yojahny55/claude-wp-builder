/**
 * consent.mjs: what a request, a stored name or a button label is, and what the three consent
 * checks (SEC-047, SEC-048, SEC-049) conclude from a set of measured pages. Pure functions over
 * bin/lib/trackers.json, with no browser, so tests/checks/audit-consent-probe.sh can exercise
 * every rule. bin/consent-probe.mjs does the measuring.
 *
 * A verdict says what was measured before the visitor chose anything. It never says whether the
 * site meets a law: that depends on facts no browser can see.
 */
import { readFileSync } from 'node:fs';
import thirdParty from './third-party.cjs';

export const DATA = JSON.parse(readFileSync(new URL('./trackers.json', import.meta.url), 'utf8'));

const services = DATA.services.map((s) => ({ ...s, path: s.path && new RegExp(s.path), query: s.query && new RegExp(s.query) }));
const entryRules = Object.entries(DATA.entries).map(([cls, list]) => [cls, list.map((r) => new RegExp(r))]);
const onHosts = (url, hosts) => hosts.length > 0 && thirdParty.isBlocked(url, { block: hosts });

/** Same site: the audited host without its www, any subdomain of it, and the hosts the operator named. */
export function isOwn(url, site, ownHosts = []) {
  const apex = thirdParty.hostOf(site).replace(/^www\./, '');
  return onHosts(url, [`.${apex}`, ...ownHosts]);
}

/**
 * { kind, group, vendor } of one request. kind is own | tracker | embed | unknown. `embed` is every
 * known service that is not a tracker: fonts, maps, video, captcha, social, cookieless analytics.
 */
export function classifyUrl(url, { site, ownHosts = [], trackerHosts = [] }) {
  let u;
  try { u = new URL(url); } catch { return { kind: 'own' }; }
  if (!/^(https?|wss?):$/.test(u.protocol)) return { kind: 'own' };
  if (onHosts(url, trackerHosts)) return { kind: 'tracker', group: 'declared', vendor: 'declared with --tracker-hosts' };
  for (const s of services) {
    if (s.hosts[0] !== '*' && !onHosts(url, s.hosts)) continue;
    if ((s.path && !s.path.test(u.pathname)) || (s.query && !s.query.test(u.search.slice(1)))) continue;
    return { kind: DATA.trackerGroups.includes(s.group) ? 'tracker' : 'embed', group: s.group, vendor: s.vendor };
  }
  return isOwn(url, site, ownHosts) ? { kind: 'own' } : { kind: 'unknown' };
}

/** Hosts that hold nothing but trackers: safe to refuse at the resolver, whatever the path. */
export function trackerOnlyHosts(trackerHosts = []) {
  return [...new Set([...trackerHosts, ...services
    .filter((s) => DATA.trackerGroups.includes(s.group) && !s.path && s.hosts[0] !== '*')
    .flatMap((s) => s.hosts)])];
}

/** essential | non-essential | unknown, for a cookie name or a storage key. */
export function classifyEntry(name) {
  for (const [cls, rules] of entryRules) if (rules.some((r) => r.test(name))) return cls;
  return 'unknown';
}

// Reject is read first: "accept only necessary" and "no acepto" both hold a word of consent.
const LABELS = [
  // A negation at most two words before a word of consent, with no punctuation between them:
  // "don't allow", "nicht akzeptieren", "no estoy de acuerdo", but not "No problem, accept".
  ['reject', /(^|[^\p{L}])(do not|don[’']?t|not|no|non|não|nao|pas|nicht) ([\p{L}’']+ ){0,2}([jl][’'])?(accept|agree|allow|consent|acept|aceit|accett|akzept|zustimm|erlaub|permit|einverstanden|de acuerdo|d[’']accord|concord|autori[sz])/iu],
  ['reject', /\b(reject|refuse|decline|deny|disagree|opt[ -]?out)|\b(only|just) (the )?(strictly )?(necessary|essential|required)|\b(necessary|essential|required)( cookies)? only|\b(accept|allow|use) (the )?(strictly )?(necessary|essential|required)|without accepting|n[’']accepte|do not (accept|allow|consent)|rechaz|deneg|rehus|no (acepto|aceptar|permitir)|(solo|sólo|únicamente) (las )?(cookies )?(estrictamente )?(necesari|esencial|técnic)|refuser|sans accepter|uniquement (les )?(cookies )?(nécessaires|essentiels)|ablehn|verweiger|nur (die )?(technisch )?(notwendig|erforderlich|essen[tz]iell)|rifiut|senza accettare|solo (i )?(cookie )?(necessari|tecnici|essenziali)|rejeit|recus|(apenas|somente) (os )?(cookies )?(necessári|essencia)/i],
  ['settings', /\b(settings?|preferences?|customi[sz]e|manage|options|configure|more choices)\b|configur|preferenc|personaliz|gestionar|ajustes|paramètres|paramétrer|personnaliser|préférences|gérer|einstellungen|anpassen|gestisci|preferenze|opções|gerir|gerenciar/i],
  ['accept', /\b(accept|agree|allow|consent|got it|i understand)|^\s*ok(ay)?\W*$|acept|permitir|entendido|de acuerdo|aceit|concord|autoris|j'ai compris|akzeptier|zustimm|einverstanden|verstanden|accett|consenti|ho capito/i],
];
export function classifyLabel(text) {
  const t = String(text || '').replace(/\s+/g, ' ').trim();
  if (!t || t.length > 60) return null;
  for (const [cls, re] of LABELS) if (re.test(t)) return cls;
  return null;
}

const uniq = (list) => [...new Set(list)];
const names = (list, n = 8) => { const u = uniq(list); return u.slice(0, n).join(', ') + (u.length > n ? ` and ${u.length - n} more` : ''); };
const hostNames = (reqs) => names(reqs.map((r) => (r.vendor ? `${r.vendor} (${r.host})` : r.host)));

/**
 * The three checks over the measured pages. A page is
 *   { path, requests[], entries[], declared[], mechanisms[], notice, incomplete? } or { path, unmeasured }.
 * A finding on one page stands whatever happened to the others; a pass needs every page read.
 */
export function verdicts(pages, { allowTrackers = false } = {}) {
  const read = pages.filter((p) => !p.unmeasured);
  const gaps = pages.filter((p) => p.unmeasured || p.incomplete).map((p) => `${p.path}: ${p.unmeasured || p.incomplete}`);
  const all = (key) => read.flatMap((p) => p[key] || []);
  const on = (key, test) => read.filter((p) => (p[key] || []).some(test)).map((p) => p.path);
  const fail = (check, severity, message, paths) => ({ check, status: 'FAIL', severity, message, pages: paths });
  const clean = (check, status, message) => (gaps.length
    ? { check, status: 'UNMEASURED', reason: `not every page could be read (${gaps.join('; ')})` }
    : { check, status, ...(status === 'N/A' ? { reason: message } : { message }) });

  const requests = all('requests');
  const isTracker = (r) => r.kind === 'tracker';
  const isOther = (r) => r.kind === 'embed' || r.kind === 'unknown';
  const trackers = requests.filter(isTracker);
  const stopped = trackers.filter((r) => r.blocked);

  let c47;
  if (trackers.length) {
    c47 = fail('SEC-047', 'WARNING', `Requests to trackers before the visitor made a choice: ${hostNames(trackers)}`, on('requests', isTracker));
  } else if (requests.some(isOther)) {
    const embeds = requests.filter((r) => r.kind === 'embed'), unknown = requests.filter((r) => r.kind === 'unknown');
    c47 = fail('SEC-047', 'INFO', 'No known tracker, but other third parties were contacted before the visitor made a choice'
      + (embeds.length ? `; embedded services: ${hostNames(embeds)}` : '')
      + (unknown.length ? `; not on any list, confirm what they are for: ${hostNames(unknown)}` : ''), on('requests', isOther));
  } else c47 = clean('SEC-047', 'PASS', 'No third party was contacted before the visitor made a choice');

  const entries = all('entries');
  const is = (cls) => (e) => e.class === cls;
  let c48;
  if (entries.some(is('non-essential'))) {
    c48 = fail('SEC-048', 'WARNING', `Non-essential cookies or storage written before the visitor made a choice: ${names(entries.filter(is('non-essential')).map((e) => e.name))}`,
      on('entries', is('non-essential')));
  } else if (stopped.length) {
    c48 = { check: 'SEC-048', status: 'UNMEASURED',
      reason: `third-party trackers were stopped by the probe, so the cookies they set were never written (${names(stopped.map((r) => r.host))}); --allow-trackers measures them` };
  } else if (entries.some(is('unknown'))) {
    c48 = fail('SEC-048', 'INFO', `Cookies or storage no list knows were written before the visitor made a choice, confirm what they are for: ${names(entries.filter(is('unknown')).map((e) => e.name))}`,
      on('entries', is('unknown')));
  } else c48 = clean('SEC-048', 'PASS', 'Only essential cookies and storage, or none, before the visitor made a choice');

  // Judged page by page: a notice on the home page says nothing about a landing page without one.
  const some = (list) => list.length > 0;
  const needs = (p) => (p.requests || []).some(isTracker) || some(p.declared || []) || (p.entries || []).some(is('non-essential'));
  const needing = read.filter(needs);
  const refusable = needing.filter((p) => p.notice?.reject);
  const settingsOnly = needing.filter((p) => p.notice && !p.notice.reject && p.notice.settings);
  const closed = needing.filter((p) => p.notice && !p.notice.reject && !p.notice.settings);
  const without = needing.filter((p) => !p.notice);
  const hidden = without.filter((p) => some(p.mechanisms || []));
  const viaManager = without.filter((p) => !hidden.includes(p) && !allowTrackers && (p.requests || []).some((r) => r.blocked && r.group === 'tag-manager'));
  const bare = without.filter((p) => !hidden.includes(p) && !viaManager.includes(p));
  const paths = (list) => list.map((p) => p.path);
  const choices = (p) => names(p.notice.controls.map((c) => `"${c.label}"`));
  const present = (list) => names(list.flatMap((p) => [
    ...[...(p.requests || []).filter(isTracker), ...(p.declared || [])].map((r) => `${r.vendor} (${r.host})`),
    ...(p.entries || []).filter(is('non-essential')).map((e) => e.name)]));
  let c49;
  if (closed.length || bare.length) {
    c49 = fail('SEC-049', 'WARNING', [
      ...(closed.length ? [`The consent notice offers no way to refuse: ${choices(closed[0])}`] : []),
      ...(bare.length ? [`Trackers or non-essential storage are present and no consent notice was found: ${present(bare)}`] : []),
    ].join('. '), paths([...closed, ...bare]));
  } else if (settingsOnly.length) {
    c49 = fail('SEC-049', 'INFO', `The first layer of the consent notice has no refuse button, only settings: ${choices(settingsOnly[0])}. The second layer was not opened`, paths(settingsOnly));
  } else if (hidden.length) {
    c49 = { check: 'SEC-049', status: 'UNMEASURED',
      reason: `${names(hidden.flatMap((p) => p.mechanisms))} is loaded but showed no notice on ${paths(hidden).join(', ')}; it may hide it from this network location (by country), so whether it lets a visitor refuse was not seen` };
  } else if (viaManager.length) {
    c49 = { check: 'SEC-049', status: 'UNMEASURED',
      reason: `no notice was seen on ${paths(viaManager).join(', ')}, but the third-party tag manager that could load one was stopped by the probe; --allow-trackers measures it` };
  } else if (refusable.length) {
    c49 = clean('SEC-049', 'PASS', `The consent notice offers a refuse button: ${choices(refusable[0])}`);
  } else c49 = clean('SEC-049', 'N/A', 'no known tracker was requested or declared, and no non-essential storage was written');
  return [c47, c48, c49];
}
