#!/usr/bin/env node
/**
 * consent-probe.mjs: what a page does before the visitor answers the cookie notice.
 *
 * Why: no audit check looked. A site whose analytics and advertising pixels loaded on the first
 * request, with a notice drawn on top of them, passed every category. SEC-047 (requests to
 * trackers), SEC-048 (non-essential cookies and storage) and SEC-049 (a notice that exists and
 * lets the visitor refuse) are measured here.
 *
 *   node bin/consent-probe.mjs --site <origin> --pages </,/contact/> [--out <file.json>]
 *        [--allow-trackers] [--own-hosts <h1,.h2>] [--tracker-hosts <h1,.h2>]
 *        [--settle <s>] [--page-timeout <s>]
 *
 * Each page is a first visit: a new browser context, nothing pressed. The report lists the third
 * parties contacted, the names of the cookies and storage keys written, the trackers the markup
 * declares but holds back, and the consent notice with its buttons. Never a stored value, and no
 * query string: both identify a visitor.
 *
 *   - Tracker requests are recorded and stopped. The attempt is the evidence, and a visit by an
 *     audit does not belong in the client's analytics. Three layers stop them, because none sees
 *     everything: a route (workers included), a CDP interceptor (each hop of a redirect, which a
 *     route is not shown) and a resolver rule (a beacon sent while the page closes). The cookies
 *     they would have set are therefore not written, and SEC-048 says so; --allow-trackers lets
 *     them through and measures it.
 *   - Nothing is pressed, accept and reject included: some plugins store the answer on the server.
 *     The mouse is moved, because a visitor does that before choosing and themes and optimisation
 *     plugins hold scripts until then. The wheel is turned too, unless a notice is on screen: some
 *     notices take scrolling for an acceptance. What loads after it is marked phase
 *     "interaction", and `scrolled` says whether the wheel was turned.
 *   - A host that is not local runs only inside bin/prod-gate.sh; outside it the tool exits 6.
 *     A page that sends the visit to another host is stopped before it leaves.
 *
 * The lists are bin/lib/trackers.json, the rules bin/lib/consent.mjs.
 *
 * Exit codes: 0 no finding (a check can still be UNMEASURED, read the report), 1 findings,
 * 2 could not measure (no playwright-core, no Chromium, no page answered), 3 crash,
 * 6 a public host outside the production gate, 64 usage.
 */
import './lib/stdio-blocking.mjs';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { findBrowser } from './lib/browsers.mjs';
import { DATA, classifyEntry, classifyLabel, classifyUrl, isOwn, trackerOnlyHosts, verdicts } from './lib/consent.mjs';
import thirdParty from './lib/third-party.cjs';

const MAX_PAGES = 10;
const USAGE = 'usage: consent-probe.mjs --site <origin> --pages </,/contact/> [--out <file.json>] [--allow-trackers] '
  + '[--own-hosts <h1,.h2>] [--tracker-hosts <h1,.h2>] [--settle <s>] [--page-timeout <s>]';
const here = dirname(fileURLToPath(import.meta.url));
const say = (msg) => process.stderr.write(`consent-probe: ${msg}\n`);
const errMsg = (e) => String((e && e.message) || e).split('\n')[0];

function usage(msg) {
  say(msg);
  process.stderr.write(USAGE + '\n');
  process.exit(64);
}

function parseArgs(argv) {
  const o = { settle: 3, pageTimeout: 45, allowTrackers: false, ownHosts: [], trackerHosts: [] };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    const next = () => { if (i + 1 >= argv.length) usage(`${a} needs a value`); return argv[++i]; };
    const seconds = () => { const n = Number(next()); if (!Number.isFinite(n) || n <= 0) usage(`${a} needs a positive number of seconds`); return n; };
    const hosts = () => { const h = thirdParty.parseHosts(next()); if (!h.length) usage(`${a} names no host`); return h; };
    switch (a) {
      case '--site': o.site = next(); break;
      case '--pages': o.pages = next().split(',').map((s) => s.trim()).filter(Boolean); break;
      case '--out': o.out = next(); break;
      case '--allow-trackers': o.allowTrackers = true; break;
      case '--own-hosts': o.ownHosts = hosts(); break;
      case '--tracker-hosts': o.trackerHosts = hosts(); break;
      case '--settle': o.settle = seconds(); break;
      case '--page-timeout': o.pageTimeout = seconds(); break;
      case '-h': case '--help': process.stdout.write(USAGE + '\n'); process.exit(0); break;
      default: usage(`unknown argument ${a}`);
    }
  }
  if (!o.site) usage('--site is required');
  if (!/^https?:\/\//i.test(o.site) || !thirdParty.hostOf(o.site)) usage(`--site is not an http(s) URL: ${o.site}`);
  if (!o.pages?.length) usage('--pages is required');
  if (o.pages.length > MAX_PAGES) usage(`${o.pages.length} pages; at most ${MAX_PAGES}, one per template is enough`);
  o.urls = o.pages.map((p) => {
    let u;
    try { u = new URL(p, o.site); } catch { usage(`--pages entry is not a URL or path: ${p}`); }
    // Another host would be reached without the gate --site was checked against.
    if (u.hostname !== new URL(o.site).hostname) usage(`--pages entry is on another host than --site: ${p}`);
    return u.href;
  });
  return o;
}

// The one definition of a local host is bin/lib/local-host.sh, which the gate itself uses.
// Anything it cannot answer (no bash) counts as public: the side that asks for the gate.
function needsGate(site) {
  const bare = (h) => String(h || '').toLowerCase().replace(/^www\./, '');
  const host = thirdParty.hostOf(site);
  if (bare(process.env.WP_AUDIT_GATE_HELD) === bare(host)) return false;
  return spawnSync('bash', ['-c', '. "$1" && host_is_local "$2"', '_', join(here, 'lib/local-host.sh'), host]).status !== 0;
}

async function loadChromium() {
  const tries = process.env.PLAYWRIGHT_CORE
    ? [pathToFileURL(resolve(process.env.PLAYWRIGHT_CORE, 'index.mjs')).href]
    : ['playwright-core', pathToFileURL(join(process.cwd(), 'node_modules/playwright-core/index.mjs')).href];
  for (const t of tries) {
    try { return (await import(t)).chromium; } catch { /* next */ }
  }
  return null;
}

function withTimeout(p, ms, what) {
  let t;
  return Promise.race([p, new Promise((_, rej) => { t = setTimeout(() => rej(new Error(`${what} timed out after ${ms / 1000}s`)), ms); })])
    .finally(() => clearTimeout(t));
}

/* Runs inside each frame. Reads; writes nothing. */
function readFrame({ mechanisms, main, visible, consentFrame }) {
  const attempt = (f, fallback) => { try { return f(); } catch { return fallback; } };
  const keys = (name) => attempt(() => Object.keys(window[name]), []);

  // What the markup declares: URLs in the attributes of scripts and frames, and in inline script
  // text. A script held back by a consent plugin or an optimiser is still in one of the two.
  const urls = new Set();
  const inline = [];
  for (const el of document.querySelectorAll('script, iframe')) {
    if (el.tagName === 'SCRIPT' && /json|speculationrules|importmap/i.test(el.type)) continue;
    for (const { value } of el.attributes) if (/^(https?:)?\/\//i.test(value.trim())) urls.add(value.trim());
    if (el.tagName === 'SCRIPT' && !el.src) inline.push(el.textContent);
  }
  for (const m of inline.join('\n').slice(0, 2e6).matchAll(/(?:https?:)?\/\/[a-z0-9.-]+\.[a-z]{2,}\/[^\s"'`<>\\)]*/gi)) urls.add(m[0]);

  const found = mechanisms.filter((m) => m.globals.some((g) => attempt(() => window[g] !== undefined, false))
    || (m.selector && document.querySelector(m.selector))).map((m) => m.name);

  // The notice: a visible box in the first view, named or worded like a consent notice, with
  // buttons. Open shadow roots are walked because several platforms draw theirs inside one.
  const elements = [];
  const walk = (root) => { for (const el of root.querySelectorAll('*')) { elements.push(el); if (el.shadowRoot) walk(el.shadowRoot); } };
  walk(document);
  const seen = (el) => {
    if (!el.checkVisibility({ checkOpacity: true, checkVisibilityCSS: true, opacityProperty: true, visibilityProperty: true })) return false;
    const r = el.getBoundingClientRect();
    return r.width > 0 && r.height > 0 && r.bottom > 0 && r.right > 0 && r.top < innerHeight && r.left < innerWidth;
  };
  const known = mechanisms.map((m) => m.selector).filter(Boolean).join(', ');
  const word = /cookie|consent|gdpr|rgpd|lgpd|ccpa/i;
  // A hidden frame still stores and declares; it just shows no notice.
  const boxes = !visible ? [] : elements.filter((el) => {
    if (el === document.documentElement || el === document.body) return consentFrame && el === document.body;
    if (el.matches(known)) return true;
    const named = word.test(`${el.id} ${el.getAttribute('class') || ''} ${el.getAttribute('aria-label') || ''}`);
    return (named || el.matches('dialog, [role="dialog"], [role="alertdialog"]')) && word.test(el.textContent);
  });
  const controls = [];
  const taken = new Set();
  for (const box of boxes) {
    const inside = [];
    const collect = (root) => { for (const el of root.querySelectorAll('*')) { inside.push(el); if (el.shadowRoot) collect(el.shadowRoot); } };
    collect(box);
    if (box.shadowRoot) collect(box.shadowRoot);
    const labels = inside.filter((el) => el.matches('button, a, [role="button"], input[type="button"], input[type="submit"]') && !taken.has(el) && seen(el))
      .map((el) => { taken.add(el); return (el.innerText || el.value || el.getAttribute('aria-label') || '').replace(/\s+/g, ' ').trim().slice(0, 80); }).filter(Boolean);
    if (labels.length) controls.push(labels);
  }

  // Google Consent Mode: a default set before the tag loads. Evidence, not a verdict.
  const consentMode = main ? attempt(() => [...window.dataLayer].filter((e) => e && e[0] === 'consent' && e[1] === 'default').map((e) => ({ ...e[2] })), []) : [];
  return { origin: location.origin, urls: [...urls], found, controls, consentMode,
    storage: [...keys('localStorage').map((name) => ({ name, store: 'localStorage' })), ...keys('sessionStorage').map((name) => ({ name, store: 'sessionStorage' }))] };
}

async function measure(browser, o, url, path) {
  // Service workers are off: their requests bypass the route.
  const context = await browser.newContext({ serviceWorkers: 'block', viewport: { width: 1366, height: 768 } });
  const opts = { site: o.site, ownHosts: o.ownHosts, trackerHosts: o.trackerHosts };
  const requests = new Map();
  const scripts = new Set();
  let phase = 'load';
  const record = (u) => {
    const c = classifyUrl(u, opts);
    scripts.add(u);
    if (c.kind === 'own') return;
    const { host, protocol, pathname } = new URL(u);
    const key = `${host} ${c.vendor || ''} ${phase}`;
    const row = requests.get(key);
    if (row) { row.count++; return; }
    requests.set(key, { host, ...c, phase, count: 1, sample: `${protocol}//${host}${pathname}`, ...(c.kind === 'tracker' ? { blocked: !o.allowTrackers } : {}) });
  };
  try {
    context.on('request', (r) => record(r.url()));
    if (!o.allowTrackers) {
      await context.route((u) => classifyUrl(u.href, opts).kind === 'tracker', (route) => route.abort('blockedbyclient'));
    }
    const page = await context.newPage();
    // A route is not shown the later hops of a redirect. Site isolation is off (see launch), so
    // this one session covers every frame of the page.
    const cdp = await context.newCDPSession(page);
    const { frameTree } = await cdp.send('Page.getFrameTree');
    let leftTo;
    cdp.on('Fetch.requestPaused', ({ requestId, redirectedRequestId, request, resourceType, frameId }) => {
      const leaves = resourceType === 'Document' && frameId === frameTree.frame.id && !isOwn(request.url, o.site);
      if (leaves) leftTo = new URL(request.url).host;
      const stop = leaves || (!o.allowTrackers && classifyUrl(request.url, opts).kind === 'tracker');
      // A hop stopped here never becomes a request event, so it is recorded here.
      if (stop && !leaves && redirectedRequestId) record(request.url);
      // The request may be gone by the time the answer arrives; nothing is left to stop then.
      (stop ? cdp.send('Fetch.failRequest', { requestId, errorReason: 'BlockedByClient' }) : cdp.send('Fetch.continueRequest', { requestId })).catch(() => {});
    });
    await cdp.send('Fetch.enable', { patterns: [{ urlPattern: '*' }] });
    page.on('websocket', (ws) => record(ws.url()));
    page.on('dialog', (d) => d.dismiss().catch(() => {}));
    const ms = o.pageTimeout * 1000;
    const left = () => `the page sends the visit to another host (${leftTo}), which was not followed`;
    let res;
    try { res = await page.goto(url, { waitUntil: 'domcontentloaded', timeout: ms }); }
    catch (e) { return { path, unmeasured: leftTo ? left() : `network: the page did not answer (${errMsg(e)})` }; }
    const status = res ? res.status() : 0;
    if ([401, 403, 429, 503].includes(status)) return { path, unmeasured: `host blocked the request or is closed (HTTP ${status})` };
    if (status >= 400) return { path, unmeasured: `the page answered HTTP ${status}` };
    let incomplete;
    await page.waitForLoadState('load', { timeout: ms }).catch(() => { incomplete = `network: still loading after ${o.pageTimeout}s`; });
    await page.waitForTimeout(o.settle * 1000);
    if (leftTo) return { path, unmeasured: left() };

    const read = async () => {
      const out = [];
      for (const frame of page.frames()) {
        const main = frame === page.mainFrame();
        try {
          const visible = main || await (await frame.frameElement()).isVisible();
          const consentFrame = !main && DATA.mechanisms.some((m) => m.url && new RegExp(m.url, 'i').test(frame.url()));
          out.push(await withTimeout(frame.evaluate(readFrame, { mechanisms: DATA.mechanisms, main, visible, consentFrame }), ms, 'reading the page'));
        } catch (e) {
          if (main) throw e;
          // A frame that went away has nothing left to read; one that is still there is a gap.
          if (!frame.isDetached()) incomplete = `a frame could not be read (${thirdParty.hostOf(frame.url()) || 'no host'}: ${errMsg(e)})`;
        }
      }
      return out;
    };
    // A box is the notice when it offers an answer. A lone "Cookie settings" link in a footer does not.
    const offered = (list) => list.flatMap((f) => f.controls)
      .map((labels) => labels.map((label) => ({ label, role: classifyLabel(label) })))
      .filter((labels) => labels.some((c) => c.role === 'accept' || c.role === 'reject')).flat();
    let atRest, frames;
    try {
      atRest = offered(await read());
      phase = 'interaction';
      await page.mouse.move(200, 200);
      await page.mouse.move(400, 300);
      if (!atRest.length) await page.mouse.wheel(0, 200);
      await page.waitForTimeout(o.settle * 1000);
      if (leftTo) return { path, unmeasured: left() };
      frames = await read();
    } catch (e) { return { path, unmeasured: `the page could not be read (${errMsg(e)})` }; }

    const entries = [];
    const addEntry = (name, store, where) => entries.push({ name, store, party: isOwn(where, o.site, o.ownHosts) ? 'first' : 'third', from: thirdParty.hostOf(where), class: classifyEntry(name) });
    for (const c of await context.cookies()) {
      addEntry(c.name, 'cookie', `http://${c.domain.replace(/^\./, '')}`);
      if (c.expires > 0) entries.at(-1).days = Math.round((c.expires - Date.now() / 1000) / 86400);
    }
    for (const f of frames) for (const s of f.storage) addEntry(s.name, s.store, f.origin);

    const asked = [...requests.values()];
    const declared = new Map();
    for (const f of frames) for (const raw of f.urls) {
      const u = raw.startsWith('//') ? `https:${raw}` : raw;
      const c = classifyUrl(u, opts);
      const host = thirdParty.hostOf(u);
      if (c.kind === 'tracker' && !asked.some((r) => r.vendor === c.vendor)) declared.set(`${host} ${c.vendor}`, { host, ...c });
    }
    const loaded = [...scripts];
    const mechanisms = [...new Set([...frames.flatMap((f) => f.found),
      ...DATA.mechanisms.filter((m) => m.url && loaded.some((u) => new RegExp(m.url, 'i').test(u))).map((m) => m.name)])];
    const controls = atRest.length ? atRest : offered(frames);
    const has = (role) => controls.some((c) => c.role === role);
    return { path, url: page.url(), ...(incomplete ? { incomplete } : {}), scrolled: !atRest.length, requests: asked, entries, declared: [...declared.values()], mechanisms,
      notice: controls.length ? { accept: has('accept'), reject: has('reject'), settings: has('settings'), controls } : null,
      consentMode: frames.flatMap((f) => f.consentMode) };
  } finally {
    await context.close().catch(() => {});
  }
}

async function main() {
  const o = parseArgs(process.argv.slice(2));
  if (needsGate(o.site)) {
    say(`${thirdParty.hostOf(o.site)} is not a local host; run it through the gate: bin/prod-gate.sh <host> -- node bin/consent-probe.mjs ...`);
    process.exit(6);
  }
  const report = { site: o.site, at: new Date().toISOString(), trackersLetThrough: o.allowTrackers,
    scope: 'What the browser did on a first visit before any choice. Not a legal assessment.', checks: [], pages: [] };
  const write = () => {
    const json = JSON.stringify(report, null, 2) + '\n';
    if (!o.out) { process.stdout.write(json); return; }
    mkdirSync(dirname(resolve(o.out)), { recursive: true });
    writeFileSync(o.out, json);
  };
  const cannot = (reason) => {
    report.checks = ['SEC-047', 'SEC-048', 'SEC-049'].map((check) => ({ check, status: 'UNMEASURED', reason }));
    write();
    say(`could not measure: ${reason}`);
    process.exit(2);
  };

  const chromium = await loadChromium();
  if (!chromium) cannot('needs Tier 3: playwright-core not found (set PLAYWRIGHT_CORE); nothing is installed');
  const executablePath = findBrowser('chromium');
  if (!executablePath) cannot('needs Tier 3: no existing Chromium (set WP_BROWSER_CHROMIUM); nothing is downloaded');
  const rules = trackerOnlyHosts(o.trackerHosts).flatMap((h) => (h.startsWith('.') ? [h.slice(1), `*${h}`] : [h])).map((h) => `MAP ${h} ~NOTFOUND`);
  let browser;
  // Every frame in one process, so the page's CDP session sees the requests of all of them.
  const args = ['--disable-site-isolation-trials', '--disable-features=IsolateOrigins,site-per-process'];
  if (!o.allowTrackers) args.push(`--host-resolver-rules=${rules.join(', ')}`);
  try { browser = await chromium.launch({ executablePath, args }); }
  catch (e) { cannot(`needs Tier 3: Chromium failed to launch (${errMsg(e)})`); }
  try {
    for (const [i, url] of o.urls.entries()) report.pages.push(await measure(browser, o, url, o.pages[i]));
  } finally {
    await browser.close().catch(() => {});
  }
  if (report.pages.every((p) => p.unmeasured)) cannot(report.pages.map((p) => `${p.path}: ${p.unmeasured}`).join('; '));
  report.checks = verdicts(report.pages, { allowTrackers: o.allowTrackers });
  write();
  for (const c of report.checks) say(`${c.check} ${c.status}${c.severity ? ` ${c.severity}` : ''}: ${c.message || c.reason}`);
  const found = report.checks.some((c) => c.status === 'FAIL');
  process.exit(found ? 1 : 0);
}

main().catch((e) => { say(e.stack || e); process.exit(3); });
