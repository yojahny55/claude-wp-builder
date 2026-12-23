#!/usr/bin/env node
/**
 * focus-probe.mjs: A11Y-075, one focus indicator per form field, measured.
 *
 * A form field often sits inside a box that draws the focus ring for it (`.box:focus-within`),
 * with its own outline cleared. A global `:focus-visible { outline }` that loads later and ties
 * on specificity turns the field's outline back on, and the visitor sees two rings, one inside
 * the other. Reading the CSS does not show it (`outline: 0` is right there), and neither does
 * reading the field alone: the second ring is on another element, often a decorative sibling.
 *
 * For every visible field of every page, the tool blurs, snapshots, focuses and snapshots again:
 * the field, its 4 nearest ancestors, the children of those ancestors, and the ::before/::after
 * of all of them. What appears or changes on focus is an indicator:
 *
 *   - an outline; a box-shadow layer that surrounds the box (no offset); the changed sides of
 *     a border. A shadow with an offset is an elevation, not a ring, and is ignored. So is
 *     anything fully transparent, hidden, or cut away by an overflow:hidden ancestor.
 *   - An element that was hidden and shows on focus (a ring faded in by opacity) counts with
 *     everything it draws, if it surrounds the field. A suggestion list that opens does not.
 *   - The layers of one box-shadow are one indicator (a two-tone ring is one ring).
 *   - Bands that touch (within 1px on every side they share) are one indicator: a border that
 *     changes colour with a ring glued to it reads as one line. A gap between them is what
 *     makes two.
 *
 * The page is scrolled once, and each field is scrolled into view and given time to be revealed:
 * scroll animations keep a footer transparent until then. Every field measured is listed with its indicators, so a report can say what was looked at.
 * A field that is hidden (a closed dialog) or does not take the focus (an inert slide) is listed
 * as `unmeasured`. A field with no indicator is listed too, but is not a finding here: a
 * background change or the caret can be the indicator, which A11Y-025/026 judge.
 *
 * Only fields are focused, nothing is typed, clicked or submitted. A page behind a login needs
 * --storage-state, a Playwright storageState file; a page that redirects elsewhere (the login
 * form) is `unmeasured`, never a pass.
 *
 * usage: focus-probe.mjs --site <origin> --pages </a/,/b/> [--viewports desktop,mobile,360]
 *          [--selector <css>] [--storage-state <file.json>] [--out <file.json>]
 * output: JSON { site, pages: [{ path, viewport, fields: [{ selector, indicators }], failing }], unmeasured }
 *   indicators = [{ selector, kind, value }] per visible ring; `parts` holds the bands of a merged one.
 * exit 0 = no field shows two, 1 = at least one does, 2 = no browser or playwright-core, a page
 * that could not be measured or not one field measured, 3 = crash, 64 = usage. Nothing is installed or downloaded.
 */
import './lib/stdio-blocking.mjs';
import { writeFileSync, existsSync, mkdirSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { findBrowser } from './lib/browsers.mjs';
import { parseViewports } from './lib/viewports.mjs';

const USAGE = 'usage: focus-probe.mjs --site <origin> --pages </a/,/b/> [--viewports desktop,mobile,360] ' +
  '[--selector <css>] [--storage-state <file.json>] [--out <file.json>]';
const FIELDS = 'textarea, select, input:not([type="hidden"]):not([type="checkbox"]):not([type="radio"])' +
  ':not([type="submit"]):not([type="button"]):not([type="reset"]):not([type="image"])';

function stop(msg, code) {
  process.stderr.write(`focus-probe: ${msg}\n`);
  if (code === 64) process.stderr.write(USAGE + '\n');
  process.exit(code);
}

function parseArgs(argv) {
  const o = { viewports: 'desktop,mobile', pages: [], selector: FIELDS };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    const next = () => { if (i + 1 >= argv.length) stop(`${a} needs a value`, 64); return argv[++i]; };
    switch (a) {
      case '--site': o.site = next(); break;
      case '--pages': o.pages = next().split(',').map((s) => s.trim()).filter(Boolean); break;
      case '--viewports': o.viewports = next(); break;
      case '--selector': o.selector = next(); break;
      case '--storage-state': o.storageState = next(); break;
      case '--out': o.out = next(); break;
      case '-h': case '--help': process.stdout.write(USAGE + '\n'); process.exit(0); break;
      default: stop(`unknown argument ${a}`, 64);
    }
  }
  if (!o.site) stop('--site is required', 64);
  if (!o.pages.length) stop('--pages is required', 64);
  try { o.siteUrl = new URL(o.site); } catch { stop(`--site is not a URL: ${o.site}`, 64); }
  if (o.storageState && !existsSync(o.storageState)) stop(`--storage-state ${o.storageState} does not exist`, 64);
  try { o.vp = parseViewports(o.viewports); } catch (e) { stop(e.message, 64); }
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
async function probePage(css) {
  const LEVELS = 4, TOUCH = 1, SETTLE_MAX = 2000, REVEAL = 200, MAX_SCREENS = 60;
  const SIDES = ['top', 'right', 'bottom', 'left'];
  const up = (n) => n.parentElement || (n.getRootNode() instanceof ShadowRoot ? n.getRootNode().host : null);
  const name = (el) => {
    const parts = [];
    for (let n = el; n && parts.length < 3; n = up(n)) {
      const tag = n.tagName.toLowerCase();
      if (n.id) { parts.unshift(`${tag}#${n.id}`); break; }
      const cls = [...n.classList].slice(0, 2).join('.');
      parts.unshift(cls ? `${tag}.${cls}` : tag);
    }
    return parts.join(' > ');
  };
  const shown = (el) => {
    const r = el.getBoundingClientRect();
    return r.width > 1 && r.height > 1 && el.checkVisibility({ opacityProperty: true, visibilityProperty: true });
  };
  const collect = (root, out = []) => {
    out.push(...root.querySelectorAll(css));
    for (const host of root.querySelectorAll('*')) if (host.shadowRoot) collect(host.shadowRoot, out);
    return out;
  };
  // rgba(1, 2, 3, 0), color(srgb 1 1 1 / 0), oklch(... / 0%). `rgb(0, 0, 0)` is black, not clear.
  const clear = (c) => c === 'transparent' || /^rgba\(.*,\s*0(\.0+)?\)$/.test(c) || /\/\s*0(\.0+)?%?\s*\)$/.test(c);
  // Computed box-shadow: `<color> <x> <y> <blur> <spread>[ inset]`, layers split on top-level commas.
  const layers = (v) => {
    if (v === 'none') return [];
    const out = [];
    let depth = 0, cur = '';
    for (const ch of v) {
      if (ch === '(') depth++;
      if (ch === ')') depth--;
      if (ch === ',' && !depth) { out.push(cur.trim()); cur = ''; } else cur += ch;
    }
    out.push(cur.trim());
    return out;
  };
  const near = (el) => {
    const set = new Set([el]);
    for (let p = up(el), i = 0; p && p !== document.documentElement && i < LEVELS; p = up(p), i++) {
      set.add(p);
      for (const c of p.children) set.add(c);
    }
    return [...set];
  };
  const read = (el, pseudo) => {
    const cs = getComputedStyle(el, pseudo);
    if (pseudo && (cs.content === 'none' || cs.content === 'normal' || cs.display === 'none'
      || cs.visibility !== 'visible' || cs.opacity === '0')) return null;
    return {
      outline: cs.outlineStyle !== 'none' && parseFloat(cs.outlineWidth) > 0 && !clear(cs.outlineColor)
        ? { value: `${cs.outlineStyle} ${cs.outlineWidth} ${cs.outlineColor} offset ${cs.outlineOffset}`,
          from: parseFloat(cs.outlineOffset) || 0, width: parseFloat(cs.outlineWidth) } : null,
      shadow: layers(cs.boxShadow),
      border: Object.fromEntries(SIDES.map((s) => {
        const w = parseFloat(cs.getPropertyValue(`border-${s}-width`)), c = cs.getPropertyValue(`border-${s}-color`);
        return [s, w > 0 && !clear(c) ? { w, value: `${cs.getPropertyValue(`border-${s}-width`)} ${c}` } : null];
      })),
    };
  };
  // `s` is null for what the visitor does not see, so what a hidden element draws is new when it shows.
  const snapshot = (nodes) => nodes.flatMap((el) => {
    const seen = shown(el);
    return [null, '::before', '::after'].map((p) => ({ el, pseudo: p, s: seen ? read(el, p) : null }));
  });
  const surrounds = (a, b) => a.top <= b.top + 1 && a.left <= b.left + 1 && a.right >= b.right - 1 && a.bottom >= b.bottom - 1;
  // The box a band is drawn around. A positioned pseudo-element has used offsets; any other is
  // taken to fill its element.
  const rectOf = (el, pseudo) => {
    const r = el.getBoundingClientRect();
    const box = { top: r.top, right: r.right, bottom: r.bottom, left: r.left };
    if (!pseudo) return box;
    const cs = getComputedStyle(el, pseudo), own = getComputedStyle(el);
    if (cs.position !== 'absolute') return box;
    const [t, rt, b, l] = SIDES.map((s) => parseFloat(cs.getPropertyValue(s)));
    if ([t, rt, b, l].some(Number.isNaN)) return box;
    return { top: r.top + parseFloat(own.borderTopWidth) + t, right: r.right - parseFloat(own.borderRightWidth) - rt,
      bottom: r.bottom - parseFloat(own.borderBottomWidth) - b, left: r.left + parseFloat(own.borderLeftWidth) + l };
  };
  // Sides of a band that no overflow-clipping ancestor cuts away.
  const uncut = (el, pseudo, band) => {
    const sign = { top: -1, left: -1, right: 1, bottom: 1 };
    const seen = {};
    for (const s of Object.keys(band.sides)) {
      const edge = band.rect[s] + sign[s] * band.sides[s][0]; // the edge of the band nearest the box centre
      let ok = true;
      for (let n = pseudo ? el : up(el); n && n !== document.body && n !== document.documentElement; n = up(n)) {
        const cs = getComputedStyle(n);
        const over = s === 'left' || s === 'right' ? cs.overflowX : cs.overflowY;
        if (over === 'visible') continue;
        const c = n.getBoundingClientRect();
        const lim = c[s] - sign[s] * parseFloat(cs.getPropertyValue(`border-${s}-width`));
        if (sign[s] > 0 ? edge >= lim - 0.1 : edge <= lim + 0.1) { ok = false; break; }
      }
      if (ok) seen[s] = band.sides[s];
    }
    return seen;
  };
  const all = (from, to) => Object.fromEntries(SIDES.map((s) => [s, [from, to]]));
  // Bands [from, to] in px outwards from the box edge, for what focus made appear or change.
  const bandsOf = (was, now) => {
    const out = [];
    if (now.outline && now.outline.value !== was?.outline?.value) {
      out.push({ kind: 'outline', value: now.outline.value, sides: all(now.outline.from, now.outline.from + now.outline.width) });
    }
    let from = Infinity, to = -Infinity;
    const drawn = [];
    for (const l of now.shadow) {
      if (was?.shadow.includes(l)) continue;
      const inset = /\binset\b/.test(l);
      const px = l.replace(/\([^()]*(\([^()]*\)[^()]*)*\)/g, '').match(/-?[\d.]+px/g)?.map(parseFloat) || [];
      const [x = 0, y = 0, blur = 0, spread = 0] = px;
      const reach = spread + blur;
      if (x || y || reach <= 0 || clear(l.slice(0, l.lastIndexOf(')') + 1))) continue;
      drawn.push(l);
      from = Math.min(from, inset ? -reach : 0);
      to = Math.max(to, inset ? 0 : reach);
    }
    if (drawn.length) out.push({ kind: 'box-shadow', value: drawn.join(', '), sides: all(from, to) });
    const sides = SIDES.filter((s) => now.border[s] && now.border[s].value !== was?.border[s]?.value);
    if (sides.length) {
      out.push({ kind: 'border', value: `${sides.join('/')} ${now.border[sides[0]].value}`,
        sides: Object.fromEntries(sides.map((s) => [s, [-now.border[s].w, 0]])) });
    }
    return out;
  };
  // Two bands are one line when they touch on every side both have.
  const touch = (a, b) => {
    const sign = { top: -1, left: -1, right: 1, bottom: 1 };
    const both = Object.keys(a.sides).filter((s) => b.sides[s]);
    return both.length > 0 && both.every((s) => {
      const [a0, a1] = a.sides[s].map((v) => sign[s] * a.rect[s] + v);
      const [b0, b1] = b.sides[s].map((v) => sign[s] * b.rect[s] + v);
      return Math.max(a0, b0) - Math.min(a1, b1) <= TOUCH;
    });
  };
  const settle = async (nodes) => {
    const set = new Set(nodes);
    await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
    const running = document.getAnimations().filter((a) => set.has(a.effect?.target) && a.effect.getTiming().iterations !== Infinity);
    await Promise.race([Promise.allSettled(running.map((a) => a.finished)), new Promise((r) => setTimeout(r, SETTLE_MAX))]);
  };
  const chain = (el) => { const out = []; for (let n = el; n; n = up(n)) out.push(n); return out; };
  // In view, and past the scroll animation that reveals it. Not laid out at all is hidden for good.
  const reveal = async (el) => {
    if (!el.getClientRects().length) return false;
    el.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' });
    if (!shown(el)) await new Promise((r) => setTimeout(r, REVEAL)); // the libraries throttle their scroll listener
    await settle(chain(el));
    return shown(el);
  };

  // Once through the page, a screen at a time, so lazy content exists before collecting.
  for (let n = 0; n < MAX_SCREENS && n * innerHeight < document.documentElement.scrollHeight; n++) {
    window.scrollTo({ top: n * innerHeight, behavior: 'instant' });
    await new Promise((r) => setTimeout(r, 60));
  }

  const out = { fields: [], failing: [], unmeasured: [] };
  for (const el of collect(document)) {
    const selector = name(el);
    if (el.disabled) continue;
    if (!(await reveal(el))) { out.unmeasured.push({ selector, reason: 'hidden (a closed dialog, drawer or tab, or a transparent native control)' }); continue; }
    const nodes = near(el);
    document.activeElement?.blur();
    await settle(nodes);
    const before = snapshot(nodes);
    el.focus();
    if (el.getRootNode().activeElement !== el) { out.unmeasured.push({ selector, reason: 'does not take the focus (inert, or a slide out of view)' }); continue; }
    await settle(nodes);
    if (el.getRootNode().activeElement !== el) { out.unmeasured.push({ selector, reason: 'the page moved the focus away' }); continue; }
    const bands = [];
    snapshot(nodes).forEach(({ el: n, pseudo, s }, i) => {
      if (!s) return;
      if (!before[i].s && !surrounds(rectOf(n, pseudo), el.getBoundingClientRect())) return;
      for (const b of bandsOf(before[i].s, s)) {
        b.rect = rectOf(n, pseudo);
        b.sides = uncut(n, pseudo, b);
        if (Object.keys(b.sides).length) bands.push({ ...b, selector: name(n) + (pseudo || '') });
      }
    });
    // Groups of bands that touch, directly or through another one.
    const groups = [];
    for (const b of bands) {
      const mine = groups.filter((g) => g.some((o) => touch(o, b)));
      const merged = [b, ...mine.flat()];
      for (const g of mine) groups.splice(groups.indexOf(g), 1);
      groups.push(merged);
    }
    const say = ({ selector: sel, kind, value }) => ({ selector: sel, kind, value });
    const indicators = groups.map((g) => (g.length === 1 ? say(g[0]) : { ...say(g[0]), parts: g.map(say) }));
    out.fields.push({ selector, indicators });
    if (indicators.length > 1) out.failing.push({ selector, indicators });
  }
  document.activeElement?.blur();
  return out;
}

const trim = (p) => p.replace(/\/+$/, '') || '/';

async function main() {
  const o = parseArgs(process.argv.slice(2));
  const chromium = await loadChromium();
  if (!chromium) stop('playwright-core not found (set PLAYWRIGHT_CORE); nothing is installed', 2);
  const executablePath = findBrowser('chromium');
  if (!executablePath) stop('no existing Chromium found (set WP_BROWSER_CHROMIUM); nothing is downloaded', 2);
  let browser;
  try { browser = await chromium.launch({ executablePath }); }
  catch (e) { stop(`Chromium failed to launch: ${String(e.message || e).split('\n')[0]}`, 2); }
  const report = { site: o.site, pages: [], unmeasured: [] };
  try {
    for (const vp of o.vp.names) {
      const ctx = await browser.newContext({ viewport: o.vp.sizes[vp], ...(o.storageState ? { storageState: o.storageState } : {}) });
      for (const p of new Set(o.pages)) {
        const page = await ctx.newPage();
        try {
          const want = new URL(p, o.siteUrl);
          const resp = await page.goto(want.href, { waitUntil: 'load', timeout: 45000 });
          if (!resp?.ok()) throw new Error(`HTTP ${resp ? resp.status() : 'no response'}`);
          const got = new URL(page.url());
          if (trim(got.pathname) !== trim(want.pathname)) throw new Error(`redirected to ${got.pathname}: pass that path, or --storage-state when it is a login`);
          await page.waitForLoadState('networkidle', { timeout: 5000 }).catch(() => {});
          const r = await page.evaluate(probePage, o.selector);
          report.pages.push({ path: p, viewport: vp, ...r });
          for (const u of r.unmeasured) report.unmeasured.push({ path: p, viewport: vp, ...u });
        } catch (e) {
          const reason = String(e.message || e).split('\n')[0];
          report.pages.push({ path: p, viewport: vp, error: reason });
          report.unmeasured.push({ path: p, viewport: vp, selector: '(page)', reason });
        }
        await page.close();
      }
      await ctx.close();
    }
  } finally { await browser.close(); }
  const json = JSON.stringify(report, null, 2) + '\n';
  if (o.out) { mkdirSync(dirname(resolve(o.out)), { recursive: true }); writeFileSync(o.out, json); }
  else process.stdout.write(json);
  // What was not measured is always said, whatever the exit code is.
  for (const u of report.unmeasured) process.stderr.write(`focus-probe: UNMEASURED ${u.viewport} ${u.path} ${u.selector}: ${u.reason}\n`);
  let measured = 0, bad = 0;
  for (const pg of report.pages) {
    measured += pg.fields?.length || 0;
    for (const f of pg.failing || []) {
      bad++;
      process.stderr.write(`focus-probe: ${pg.viewport} ${pg.path} ${f.selector}: ${f.indicators.map((i) => `${i.kind} on ${i.selector}`).join(' + ')}\n`);
    }
  }
  process.stderr.write(`focus-probe: ${measured} field(s) measured, ${bad} with more than one focus indicator\n`);
  if (!measured) process.stderr.write('focus-probe: no field was measured: this run says nothing about focus indicators\n');
  const blind = !measured || report.pages.some((pg) => pg.error);
  if (bad) process.exit(1);
  process.exit(blind ? 2 : 0);
}

main().catch((e) => { process.stderr.write(`focus-probe: ${e.stack || e}\n`); process.exit(3); });
