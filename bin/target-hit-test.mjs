#!/usr/bin/env node
/**
 * target-hit-test.mjs: A11Y-028 by hit test, not by box.
 *
 * getBoundingClientRect() (and axe's target-size, which reads the same box) says a control is
 * smaller than 24x24 when its own box is, even when an absolutely positioned ::before/::after
 * enlarges the area that answers a tap. On a real audit of a whole list of "small" controls
 * only one could not be tapped at 24x24. A pseudo-element has no box of its own to measure,
 * but it takes the hit: document.elementFromPoint() sees it as the control.
 *
 * For every candidate whose own box is under 24 in either direction (or every match of
 * --selector), with the control scrolled into view, nine points of the 24px square centred
 * on it are probed: the centre, the four edge midpoints (+-11.5 px) and four diagonal points
 * on the inscribed circle (+-8.1 px), so a round control is not failed for its corners. Each
 * must return the control, a descendant of it, or its label. Only a control that misses is
 * a finding, with the points that missed.
 *
 *   - A point outside the viewport returns null and is not probed (`unprobed`): off-screen is
 *     not a tap. A control that sits against the page edge is judged on the points that can be tapped.
 *   - A sticky header or a neighbour on top of the point is a real miss, but only if it stays
 *     there: a miss is retried with the control at the end and at the start of the viewport,
 *     and passes if any position answers every probed point.
 *   - Links inside running text (text around them in the same block) are skipped: that is the
 *     WCAG 2.5.8 inline exception. Disabled and hidden controls are skipped.
 *
 * usage: target-hit-test.mjs --site <origin> --pages </a/,/b/> [--viewports desktop,mobile]
 *          [--selector <css>] [--out <file.json>]
 * output: JSON { pages: [{ path, viewport, tested, rescued: [...], failing: [...], unprobed }] }
 *   rescued = under 24 by box but tappable at 24x24 (the false positives of a box measure);
 *   failing = { selector, box: {w,h}, missed: [{x,y,hit}] }; hit is what answered instead.
 * exit 0 = no failing control, 1 = at least one failing control, 2 = usage, no browser/playwright-core
 * or a page that could not be measured,
 * 3 = crash. Nothing is installed or downloaded.
 */
import './lib/stdio-blocking.mjs';
import { writeFileSync, existsSync, mkdirSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { findBrowser } from './lib/browsers.mjs';

const USAGE = 'usage: target-hit-test.mjs --site <origin> --pages </a/,/b/> ' +
  '[--viewports desktop,mobile] [--selector <css>] [--out <file.json>]';
const VIEWPORTS = { mobile: { width: 390, height: 844 }, tablet: { width: 768, height: 1024 },
  desktop: { width: 1440, height: 900 } };

function usage(msg, code = 2) {
  if (msg) process.stderr.write(`target-hit-test: ${msg}\n`);
  process.stderr.write(USAGE + '\n');
  process.exit(code);
}

function parseArgs(argv) {
  const o = { viewports: ['desktop', 'mobile'] };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    const next = () => { if (i + 1 >= argv.length) usage(`${a} needs a value`); return argv[++i]; };
    switch (a) {
      case '--site': o.site = next(); break;
      case '--pages': o.pages = next().split(',').map((s) => s.trim()).filter(Boolean); break;
      case '--viewports': o.viewports = next().split(',').map((s) => s.trim()).filter(Boolean); break;
      case '--selector': o.selector = next(); break;
      case '--out': o.out = next(); break;
      case '-h': case '--help': process.stdout.write(USAGE + '\n'); process.exit(0);
      default: usage(`unknown argument ${a}`);
    }
  }
  if (!o.site) usage('--site is required');
  if (!o.pages?.length) usage('--pages is required');
  try { o.siteUrl = new URL(o.site); } catch { usage(`--site is not a URL: ${o.site}`); }
  for (const v of o.viewports) if (!VIEWPORTS[v]) usage(`unknown viewport ${v}`);
  return o;
}

async function loadChromium() {
  const tries = [];
  if (process.env.PLAYWRIGHT_CORE) tries.push(pathToFileURL(resolve(process.env.PLAYWRIGHT_CORE, 'index.mjs')).href);
  else {
    tries.push('playwright-core');
    const cwdEntry = join(process.cwd(), 'node_modules', 'playwright-core', 'index.mjs');
    if (existsSync(cwdEntry)) tries.push(pathToFileURL(cwdEntry).href);
  }
  for (const t of tries) {
    try { return (await import(t)).chromium; } catch { /* next */ }
  }
  return null;
}

/* Runs inside the page. */
function hitTestPage(selector) {
  const HALF = 11.5, DIAG = 8.13, MIN = 24;
  const CONTROLS = 'a[href], button, [role="button"], [role="link"], summary, select, textarea, ' +
    'input:not([type="hidden"])';
  const visible = (el) => {
    const r = el.getBoundingClientRect(), cs = getComputedStyle(el);
    return (r.width > 0 || r.height > 0) && cs.visibility !== 'hidden' && cs.display !== 'none';
  };
  const path = (el) => {
    const parts = [];
    for (let n = el; n && n.nodeType === 1 && parts.length < 4; n = n.parentElement) {
      let s = n.tagName.toLowerCase();
      if (n.id) { parts.unshift(`${s}#${n.id}`); break; }
      const cls = [...n.classList].slice(0, 2).join('.');
      if (cls) s += '.' + cls;
      parts.unshift(s);
    }
    return parts.join(' > ');
  };
  const inRunningText = (el) => {
    if (el.tagName !== 'A') return false;
    const block = el.parentElement;
    if (!block || getComputedStyle(block).display === 'flex' || getComputedStyle(block).display === 'grid') return false;
    let own = '';
    for (const n of block.childNodes) if (n !== el && n.nodeType === 3) own += n.textContent;
    return own.replace(/\s+/g, ' ').trim().length >= 8;
  };
  const answers = (el, hit) => {
    if (!hit) return false;
    if (el === hit || el.contains(hit)) return true;
    if (el.labels) for (const l of el.labels) if (l.contains(hit)) return true;
    const lab = hit.closest && hit.closest('label');
    return !!(lab && lab.control === el);
  };
  const probe = (el) => {
    const r = el.getBoundingClientRect();
    const cx = r.left + r.width / 2, cy = r.top + r.height / 2;
    const pts = [[0, 0], [HALF, 0], [-HALF, 0], [0, HALF], [0, -HALF],
      [DIAG, DIAG], [-DIAG, DIAG], [DIAG, -DIAG], [-DIAG, -DIAG]];
    const missed = [];
    let unprobed = 0, probed = 0;
    for (const [dx, dy] of pts) {
      const x = cx + dx, y = cy + dy;
      if (x < 0 || y < 0 || x >= innerWidth || y >= innerHeight) { unprobed++; continue; }
      probed++;
      const hit = document.elementFromPoint(x, y);
      if (!answers(el, hit)) missed.push({ x: Math.round(x * 10) / 10, y: Math.round(y * 10) / 10,
        hit: hit ? path(hit) : null });
    }
    return { missed, unprobed, probed };
  };
  const list = [...document.querySelectorAll(selector || CONTROLS)].filter((el) =>
    visible(el) && !el.disabled && el.getAttribute('aria-disabled') !== 'true' && !inRunningText(el));
  const out = { tested: 0, rescued: [], failing: [], unprobed: 0 };
  for (const el of list) {
    const b = el.getBoundingClientRect();
    if (!selector && b.width >= MIN && b.height >= MIN) continue;
    out.tested++;
    let best = null;
    for (const block of ['center', 'end', 'start']) {
      el.scrollIntoView({ block, inline: 'center' });
      const res = probe(el);
      if (!best) best = res;
      if (!res.missed.length) { best = res; break; }
    }
    const box = { w: Math.round(b.width * 10) / 10, h: Math.round(b.height * 10) / 10 };
    out.unprobed += best.unprobed;
    if (best.missed.length) out.failing.push({ selector: path(el), box, missed: best.missed });
    else if (best.probed) out.rescued.push({ selector: path(el), box });
    else out.failing.push({ selector: path(el), box, missed: [], note: 'no point of the square could be probed' });
  }
  return out;
}

async function main() {
  const o = parseArgs(process.argv.slice(2));
  const chromium = await loadChromium();
  if (!chromium) usage('playwright-core not found (set PLAYWRIGHT_CORE); nothing is installed', 2);
  const executablePath = findBrowser('chromium');
  if (!executablePath) usage('no existing Chromium found (set WP_BROWSER_CHROMIUM); nothing is downloaded', 2);
  let browser;
  try { browser = await chromium.launch({ executablePath }); }
  catch (e) { usage(`Chromium failed to launch: ${String(e.message || e).split('\n')[0]}`); }
  const report = { site: o.site, pages: [] };
  try {
    for (const vp of o.viewports) {
      const ctx = await browser.newContext({ viewport: VIEWPORTS[vp] });
      for (const p of o.pages) {
        const page = await ctx.newPage();
        try {
          await page.goto(new URL(p, o.siteUrl).href, { waitUntil: 'load', timeout: 45000 });
          await page.waitForTimeout(300);
          const r = await page.evaluate(hitTestPage, o.selector || null);
          report.pages.push({ path: p, viewport: vp, ...r });
        } catch (e) {
          report.pages.push({ path: p, viewport: vp, error: String(e.message || e).split('\n')[0] });
        }
        await page.close();
      }
      await ctx.close();
    }
  } finally { await browser.close(); }
  const json = JSON.stringify(report, null, 2) + '\n';
  if (o.out) { mkdirSync(dirname(resolve(o.out)), { recursive: true }); writeFileSync(o.out, json); }
  else process.stdout.write(json);
  const bad = report.pages.some((pg) => pg.failing?.length);
  const unmeasured = report.pages.some((pg) => pg.error);
  if (unmeasured) process.stderr.write('target-hit-test: a page could not be measured (see `error` in the report)\n');
  process.exit(bad ? 1 : unmeasured ? 2 : 0);
}

main().catch((e) => { process.stderr.write(`target-hit-test: ${e.stack || e}\n`); process.exit(3); });
