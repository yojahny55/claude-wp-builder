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
 *   - scrollIntoView uses behavior 'instant': a page with `scroll-behavior: smooth` would be
 *     probed mid-scroll. The page is scrolled once in viewport steps first, for lazy content.
 *   - A stylesheet that a script adds after `load` is waited for, up to 5 s: before it is applied,
 *     a panel it hides can cover every control. One that never arrives is listed as `unmeasured`.
 *   - Never a finding, always listed as `unmeasured` (JSON and stderr, even when exit is 1):
 *     a control with no probeable point or parked off-screen (skip link), an iframe, a page
 *     with a non-ok HTTP status (a page named in --not-found is measured when it answers 404,
 *     so the 404 template has a way in). A full-screen overlay (a fixed element over 80% of the
 *     viewport, or one element answering 10 or more controls) is `blocked_by`: dismiss it
 *     with `--dismiss <css>` (click once) or `--hide <css>` and rerun.
 *   - Open shadow roots are walked, for the controls and for elementFromPoint.
 *
 *   - A control that misses can still meet WCAG 2.5.8 by its spacing exception: a 24px circle
 *     centred on it touches no other target, nor the circle of another undersized one. It stays
 *     in `failing` with `spacing_exempt: true`; only the ones with `false` are defects. One that
 *     something else covers at its centre is never exempt.
 *
 * usage: target-hit-test.mjs --site <origin> --pages </a/,/b/> [--not-found </no-such-page/>] [--viewports desktop,mobile]
 *          [--selector <css>] [--dismiss <css>] [--hide <css>] [--out <file.json>]
 * output: JSON { pages: [{ path, viewport, tested, rescued, failing, unmeasured, blocked_by, iframes, unprobed }], unmeasured: [...] }
 *   rescued = under 24 by box but tappable at 24x24 (the false positives of a box measure);
 *   failing = { selector, box: {w,h}, spacing_exempt, missed: [{x,y,hit}] }; hit is what answered instead.
 * exit 0 = no failing control, 1 = at least one failing control, 2 = usage, no browser/playwright-core,
 * a page that could not be measured or controls blocked by an overlay, 3 = crash. Nothing is installed or downloaded.
 */
import './lib/stdio-blocking.mjs';
import { writeFileSync, existsSync, mkdirSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { findBrowser } from './lib/browsers.mjs';

const USAGE = 'usage: target-hit-test.mjs --site <origin> --pages </a/,/b/> [--not-found </no-such-page/>] ' +
  '[--viewports desktop,mobile] [--selector <css>] [--dismiss <css>] [--hide <css>] [--out <file.json>]';
const VIEWPORTS = { mobile: { width: 390, height: 844 }, tablet: { width: 768, height: 1024 },
  desktop: { width: 1440, height: 900 } };

function usage(msg, code = 2) {
  if (msg) process.stderr.write(`target-hit-test: ${msg}\n`);
  process.stderr.write(USAGE + '\n');
  process.exit(code);
}

function parseArgs(argv) {
  const o = { viewports: ['desktop', 'mobile'], pages: [], notFound: [] };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    const next = () => { if (i + 1 >= argv.length) usage(`${a} needs a value`); return argv[++i]; };
    switch (a) {
      case '--site': o.site = next(); break;
      case '--pages': o.pages = next().split(',').map((s) => s.trim()).filter(Boolean); break;
      case '--not-found': o.notFound = next().split(',').map((s) => s.trim()).filter(Boolean); break;
      case '--viewports': o.viewports = next().split(',').map((s) => s.trim()).filter(Boolean); break;
      case '--selector': o.selector = next(); break;
      case '--dismiss': o.dismiss = next(); break;
      case '--hide': o.hide = next(); break;
      case '--out': o.out = next(); break;
      case '-h': case '--help': process.stdout.write(USAGE + '\n'); process.exit(0);
      default: usage(`unknown argument ${a}`);
    }
  }
  if (!o.site) usage('--site is required');
  if (!o.pages.length && !o.notFound.length) usage('--pages is required');
  try { o.siteUrl = new URL(o.site); } catch { usage(`--site is not a URL: ${o.site}`); }
  for (const v of o.viewports) if (!VIEWPORTS[v]) usage(`unknown viewport ${v}`);
  return o;
}

const CSS_QUIET = 300; // ms with no stylesheet in flight before the page counts as styled
const CSS_MAX = 5000; // how long a late stylesheet is waited for
const MAX_SCREENS = 60; // how far the page is scrolled to trigger lazy content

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
  const HALF = 11.5, DIAG = 8.13, MIN = 24, OVERLAY_MANY = 10;
  const CONTROLS = 'a[href], button, [role="button"], [role="link"], summary, select, textarea, ' +
    'input:not([type="hidden"])';
  // What a neighbour can be besides a control: a label that acts on its field, a block that takes
  // the focus or a click. They are counted for the spacing exception, never tested.
  const NEIGHBOURS = `${CONTROLS}, label, [tabindex]:not([tabindex^="-"]), [onclick]`;
  const visible = (el) => {
    const r = el.getBoundingClientRect(), cs = getComputedStyle(el);
    return (r.width > 0 || r.height > 0) && cs.visibility !== 'hidden' && cs.display !== 'none';
  };
  const up = (n) => n.parentNode || n.host || null; // crosses an open shadow root
  const path = (el) => {
    const parts = [];
    for (let n = el; n && parts.length < 4; n = up(n)) {
      if (n.nodeType !== 1) continue; // a shadow root: go on to its host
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
  // elementFromPoint stops at an open shadow host: ask inside it until nothing is deeper.
  const deepFromPoint = (x, y) => {
    let el = document.elementFromPoint(x, y);
    for (let i = 0; el && el.shadowRoot && i < 10; i++) {
      const inner = el.shadowRoot.elementFromPoint(x, y);
      if (!inner || inner === el) break;
      el = inner;
    }
    return el;
  };
  const isWithin = (el, hit) => { for (let n = hit; n; n = up(n)) if (n === el) return true; return false; };
  const answers = (el, hit) => {
    if (!hit) return false;
    if (isWithin(el, hit)) return true;
    if (el.labels) for (const l of el.labels) if (isWithin(l, hit)) return true;
    const lab = hit.closest && hit.closest('label');
    return !!(lab && lab.control === el);
  };
  const probe = (el) => {
    const r = el.getBoundingClientRect();
    const cx = r.left + r.width / 2, cy = r.top + r.height / 2;
    const pts = [[0, 0], [HALF, 0], [-HALF, 0], [0, HALF], [0, -HALF],
      [DIAG, DIAG], [-DIAG, DIAG], [DIAG, -DIAG], [-DIAG, -DIAG]];
    const missed = [];
    let unprobed = 0, probed = 0, cover = null, covered = false;
    const hits = [];
    for (const [dx, dy] of pts) {
      const x = cx + dx, y = cy + dy;
      if (x < 0 || y < 0 || x >= innerWidth || y >= innerHeight) { unprobed++; continue; }
      probed++;
      const hit = deepFromPoint(x, y);
      if (!answers(el, hit)) {
        if (!cover) cover = hit;
        if (hit) hits.push(hit);
        if (!dx && !dy) covered = true;
        missed.push({ x: Math.round(x * 10) / 10, y: Math.round(y * 10) / 10, hit: hit ? path(hit) : null });
      }
    }
    return { missed, unprobed, probed, cover, hits, covered };
  };
  // Controls, through open shadow roots too.
  const collect = (root, out, css = selector || CONTROLS) => {
    for (const el of root.querySelectorAll(css)) out.push(el);
    for (const host of root.querySelectorAll('*')) if (host.shadowRoot) collect(host.shadowRoot, out, css);
    return out;
  };
  const viewportCover = (el) => {
    for (let n = el; n; n = up(n)) {
      if (n.nodeType !== 1) continue; // a shadow root: go on to its host
      if (getComputedStyle(n).position !== 'fixed') continue;
      const r = n.getBoundingClientRect();
      if (r.width * r.height >= 0.8 * innerWidth * innerHeight) return n;
    }
    return null;
  };

  // Cut away by an overflow:hidden or clip ancestor: the visitor cannot scroll there, but
  // scrollIntoView() can, so this is asked before anything scrolls.
  const clipped = (el) => {
    let { left, right, top, bottom } = el.getBoundingClientRect();
    const cuts = (v) => v === 'hidden' || v === 'clip';
    const scrolls = (v) => v === 'auto' || v === 'scroll';
    let pos = getComputedStyle(el).position;
    for (let n = up(el); n && pos !== 'fixed'; n = up(n)) {
      if (n.nodeType !== 1) continue;
      const cs = getComputedStyle(n);
      if (n === document.body || n === document.documentElement) {
        // Clips at the viewport, sideways; a vertical lock is a modal's, not a parked control.
        if (cuts(cs.overflowX) && (right + scrollX <= 0 || left + scrollX >= innerWidth)) return true;
        continue;
      }
      if (cs.display === 'contents' || cs.display === 'inline') continue; // overflow does not apply
      // An absolute box is clipped only from its containing block up.
      if (pos === 'absolute' && cs.position === 'static' && cs.transform === 'none') continue;
      const c = n.getBoundingClientRect();
      if (cuts(cs.overflowX) && (right <= c.left || left >= c.right)) return true;
      if (cuts(cs.overflowY) && (bottom <= c.top || top >= c.bottom)) return true;
      // The visitor can bring the control into a scroller: from here up, what must be in reach
      // is the scroller itself.
      if (scrolls(cs.overflowX)) ({ left, right } = c);
      if (scrolls(cs.overflowY)) ({ top, bottom } = c);
      pos = cs.position;
    }
    return false;
  };

  const all = collect(document, []);
  const targets = collect(document, [], NEIGHBOURS).filter((el) => visible(el) && (el.tagName !== 'LABEL' || el.control));
  const list = all.filter((el) =>
    visible(el) && !el.disabled && el.getAttribute('aria-disabled') !== 'true' && !inRunningText(el));
  const out = { tested: 0, rescued: [], failing: [], unmeasured: [], blocked_by: [], unprobed: 0,
    iframes: document.querySelectorAll('iframe').length };
  if (out.iframes) out.unmeasured.push({ selector: 'iframe', reason: `${out.iframes} iframe(s): their controls are not tested` });
  // WCAG 2.5.8, spacing: the 24px circle centred on the control's box touches no other target and
  // no circle of another undersized target. `hits` is what answered at the missed points: it
  // catches a neighbour whose ::before/::after reaches past its own box. A control that does not
  // answer at its own centre is covered, and room around it does not make it usable.
  const spacingExempt = (el, { hits, covered }) => {
    if (covered) return false;
    // Not a neighbour: what is inside the control, its own label, and a block around it, except a
    // clickable one (a card that is a link): a tap that misses the control activates that.
    const related = (o) => isWithin(el, o) || (o.tagName === 'LABEL' && o.control === el)
      || (isWithin(o, el) && !o.matches('a[href], button, summary, [role="button"], [role="link"]'));
    if (hits.some((h) => targets.some((o) => !related(o) && isWithin(o, h)))) return false;
    const r = el.getBoundingClientRect();
    const cx = r.left + r.width / 2, cy = r.top + r.height / 2;
    return !targets.some((o) => {
      if (related(o) || outOfReach.has(o)) return false;
      const b = o.getBoundingClientRect();
      if (b.width <= 1 && b.height <= 1) return false;
      const dx = Math.max(b.left - cx, 0, cx - b.right), dy = Math.max(b.top - cy, 0, cy - b.bottom);
      if (Math.hypot(dx, dy) < MIN / 2) return true;
      return (b.width < MIN || b.height < MIN)
        && Math.hypot(b.left + b.width / 2 - cx, b.top + b.height / 2 - cy) < MIN;
    });
  };
  const pendingFail = [];
  // For the whole list first: testing one control moves the boxes around the next.
  const outOfReach = new Set([...new Set([...list, ...targets])].filter(clipped));
  for (const el of list) {
    const b = el.getBoundingClientRect();
    if (!selector && b.width >= MIN && b.height >= MIN) continue;
    out.tested++;
    const box = { w: Math.round(b.width * 10) / 10, h: Math.round(b.height * 10) / 10 };
    if (outOfReach.has(el)) {
      out.unmeasured.push({ selector: path(el), box, reason: 'clipped by an overflow:hidden ancestor (a closed drawer, a slide out of view)' });
      continue;
    }
    // Parked is what scrolling cannot bring in. The box is read after scrolling to the control:
    // before that it depends on where the previous control left the page.
    el.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' });
    const s = el.getBoundingClientRect();
    if ((b.width <= 1 && b.height <= 1) || s.right <= 0 || s.bottom <= 0 || s.left >= innerWidth || s.top >= innerHeight) {
      out.unmeasured.push({ selector: path(el), box, reason: 'parked off-screen or collapsed (a skip link, a hidden-until-focus control)' });
      continue;
    }
    let best = null;
    for (const block of ['center', 'end', 'start']) {
      // `instant`: a page with scroll-behavior: smooth would otherwise be probed mid-scroll.
      el.scrollIntoView({ block, inline: 'center', behavior: 'instant' });
      const res = probe(el);
      if (!best) best = res;
      if (!res.missed.length) { best = res; break; }
    }
    out.unprobed += best.unprobed;
    if (!best.probed) out.unmeasured.push({ selector: path(el), box, reason: 'no point of the 24px square is inside the viewport' });
    else if (best.missed.length) {
      // Back to the centre first: at the start of the viewport a sticky header would sit on it.
      el.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' });
      pendingFail.push({ el, selector: path(el), box, exempt: spacingExempt(el, best), missed: best.missed, cover: best.missed.length === best.probed ? best.cover : null });
    } else out.rescued.push({ selector: path(el), box });
  }
  // A cookie modal or dialog on top of the page makes every control "fail": that is the overlay
  // not being dismissed, not a target-size defect. Report those as blocked, never as failing.
  // An overlay takes every point of the control and does not contain it: a fixed app shell, or
  // the common parent of many small controls, is not one.
  const byCover = new Map();
  for (const f of pendingFail) {
    const vc = f.cover && viewportCover(f.cover);
    f.overlay = vc && !isWithin(vc, f.el) ? vc : null;
    if (f.cover && isWithin(f.cover, f.el)) f.cover = null;
    const key = f.overlay || f.cover;
    if (!key) continue;
    if (!byCover.has(key)) byCover.set(key, []);
    byCover.get(key).push(f);
  }
  for (const f of pendingFail) {
    const key = f.overlay || f.cover;
    const group = key && byCover.get(key);
    if (group && (f.overlay || group.length >= OVERLAY_MANY)) {
      let entry = out.blocked_by.find((e) => e.cover === path(key));
      if (!entry) { entry = { cover: path(key), controls: 0, selectors: [] }; out.blocked_by.push(entry); }
      entry.controls++;
      if (entry.selectors.length < 5) entry.selectors.push(f.selector);
    } else out.failing.push({ selector: f.selector, box: f.box, spacing_exempt: f.exempt, missed: f.missed });
  }
  return out;
}

/**
 * `load` does not cover a stylesheet that a script adds afterwards. Until it is applied, a panel
 * it hides can cover every control. Follows the stylesheet requests of the main frame; the
 * returned function waits until none is in flight, and resolves to false if CSS_MAX passes first.
 */
function trackStylesheets(page) {
  const pending = new Set();
  let last = 0;
  page.on('request', (r) => {
    if (r.resourceType() !== 'stylesheet' || r.frame() !== page.mainFrame()) return;
    pending.add(r);
    last = Date.now();
  });
  const done = (r) => { if (pending.delete(r)) last = Date.now(); };
  page.on('requestfinished', done);
  page.on('requestfailed', done);
  return async () => {
    const start = Date.now();
    while (Date.now() - start < CSS_MAX) {
      if (!pending.size && Date.now() - Math.max(last, start) >= CSS_QUIET) return true;
      await page.waitForTimeout(50);
    }
    return !pending.size;
  };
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
  const report = { site: o.site, pages: [], unmeasured: [] };
  try {
    for (const vp of o.viewports) {
      const ctx = await browser.newContext({ viewport: VIEWPORTS[vp] });
      for (const p of new Set([...o.pages, ...o.notFound])) {
        const page = await ctx.newPage();
        const styled = trackStylesheets(page);
        try {
          const resp = await page.goto(new URL(p, o.siteUrl).href, { waitUntil: 'load', timeout: 45000 });
          const want404 = o.notFound.includes(p);
          if (want404 && resp && resp.status() !== 404) throw new Error(`HTTP ${resp.status()}, expected 404 (--not-found)`);
          if (!resp || !(resp.ok() || want404)) throw new Error(`HTTP ${resp ? resp.status() : 'no response'}`);
          await styled();
          const notes = [];
          if (o.dismiss) {
            try { await page.locator(o.dismiss).first().click({ timeout: 3000 }); await page.waitForTimeout(400); }
            catch { notes.push(`--dismiss ${o.dismiss}: nothing to click`); }
          }
          if (o.hide) await page.addStyleTag({ content: `${o.hide} { display: none !important; }` });
          // Scroll the whole page once, a viewport at a time, so lazy content exists before collecting.
          // Capped: a page that loads more on every scroll has no end.
          const cut = await page.evaluate(async (max) => {
            const step = innerHeight;
            let y = 0;
            for (let n = 0; n < max && y < document.documentElement.scrollHeight; n++, y += step) {
              window.scrollTo({ top: y, behavior: 'instant' });
              await new Promise((r) => setTimeout(r, 100));
            }
            const more = y < document.documentElement.scrollHeight;
            window.scrollTo({ top: 0, behavior: 'instant' });
            return more;
          }, MAX_SCREENS);
          // Asked again after the scroll, which can load more CSS.
          const allStyled = await styled();
          const r = await page.evaluate(hitTestPage, o.selector || null);
          if (!allStyled) r.unmeasured.push({ selector: '(page)', reason: `a stylesheet was still loading after ${CSS_MAX / 1000} s: what is listed for this page was measured without it` });
          if (cut) r.unmeasured.push({ selector: '(page)', reason: `longer than ${MAX_SCREENS} screens, or grows on scroll: content that loads further down was not tested` });
          report.pages.push({ path: p, viewport: vp, ...r, notes });
          for (const u of r.unmeasured) report.unmeasured.push({ path: p, viewport: vp, ...u });
          for (const b of r.blocked_by) report.unmeasured.push({ path: p, viewport: vp, selector: b.selector || b.cover,
            reason: `${b.controls} control(s) are covered by ${b.cover}; dismiss it with --dismiss or --hide and rerun` });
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
  for (const u of report.unmeasured) process.stderr.write(`target-hit-test: UNMEASURED ${u.viewport} ${u.path} ${u.selector}: ${u.reason}\n`);
  const missing = report.pages.flatMap((pg) => pg.failing || []);
  if (missing.length) process.stderr.write(`target-hit-test: ${missing.length} control(s) miss the 24px square, ${missing.filter((f) => f.spacing_exempt).length} of them exempt by spacing (WCAG 2.5.8)\n`);
  const bad = report.pages.some((pg) => pg.failing?.length);
  const blind = report.pages.some((pg) => pg.error || pg.blocked_by?.length);
  process.exit(bad ? 1 : blind ? 2 : 0);
}

main().catch((e) => { process.stderr.write(`target-hit-test: ${e.stack || e}\n`); process.exit(3); });
