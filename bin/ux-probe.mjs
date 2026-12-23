#!/usr/bin/env node
/**
 * ux-probe.mjs: the usability audit's page harness — one browser, every probe, a budget
 * enforced in code.
 *
 * wp-audit-ux once ran 25 minutes on an 8-page audit while the other six auditors
 * finished in 8–14. It wrote a new script for every question (diag.mjs … diag15.mjs,
 * click_test2.mjs), each launching its own Chromium and waiting for `networkidle` on a
 * ~600 KB page with ~170 requests, and a failed selector always led to one more script,
 * never to UNMEASURED. The agent's prose now carries a budget; this tool makes it a
 * fact rather than a request:
 *
 *   - ONE launch per run. Every page is opened once per viewport, in contexts of that one
 *     browser, and every probe runs on the page already loaded. `load` plus a short
 *     settle, never `networkidle`: a page with a polling widget may never go idle.
 *   - A state file (--state, default <out dir>/ux-probe-state.json) counts across runs:
 *       launches   at most 3 per audit; the fourth run exits 3 and measures nothing;
 *       wall clock 15 minutes from the first run; after that, exit 3;
 *       attempts   a site probe that has errored twice is not run again: it is reported
 *                  `unmeasured` with each error and the probe source it ran, which is the
 *                  "selectors tried" evidence the report needs.
 *     A state file started over an hour ago belongs to an earlier audit and is replaced
 *     with a new budget; --state-reset clears one on purpose.
 *   - The wall clock is checked before every page view and probe, not only at start, and
 *     the report is written however the run ends (finished, thrown, SIGTERM/SIGINT), with
 *     `complete: false` unless every page view was attempted.
 *
 * Built-in DOM probes, run on every page at every viewport (criterion codes are the
 * UX-NNN catalog in skills/wp-audit-ux-standards/SKILL.md):
 *
 *   lineLength   UX-006  longest rendered line, in characters, per text block
 *   navCurrent   UX-008  each menu link whose href is this page: `marked` when its current-item
 *                class or attribute changes how it is drawn, or when it is drawn unlike its
 *                neighbours (null: the difference can also be a caret, an icon or a separator,
 *                so the probe does not decide), `ariaCurrent` (the attribute, which is not a
 *                mark), `visible`, and `opener`, the visible control that opens the closed menu
 *                it sits in (null: visible already, or no aria-controls points at the menu)
 *   actionGaps   UX-009  adjacent action elements closer than 8 px
 *   linkStyle    UX-018  in-text links not underlined AND not differing from the text. A link
 *                that is a whole heading, shows no text (an icon) or is drawn as a button (a
 *                border, or a background of its own on it or inside it) is not in-text
 *   imageLinks   UX-019  a > img with no alt and no other accessible name
 *   required     UX-001  required fields whose label carries no visible marker; `only_field: true`
 *                is the one field of its form, with nothing optional to be told apart from
 *   links        UX-014/015  every href on the page (desktop viewport only, since menus
 *                collapse on mobile); --links-out writes them as `href TAB page`, the
 *                input of skills/wp-cli-patterns/scripts/resolve-link-targets.php
 *
 * Site probes (--probes <module.mjs>) are where the theme-specific interactions live: the
 * login popup, AJAX pagination, a form's error state. The module's default export is an
 * array of { id, criterion, viewports?, run }, where `run({ page, url, path, viewport })`
 * returns anything JSON-serialisable, and must leave the page on `url`. A probe that times
 * out cannot be stopped, only abandoned, so the harness reloads `url` before the next one. Extending that module and rerunning is how a
 * follow-up question is asked — never a new script with its own browser.
 *
 * Third parties (bin/lib/third-party.cjs, the same allowlist the browser suite uses):
 *   --block-third-party   abort every request to a host other than --site's (its www twin and
 *                         loopback) and --allow-hosts. Widgets that answer an automated client
 *                         with 403, and analytics a clone must not feed, stop perturbing the
 *                         page being measured.
 *   --block-hosts <list>  abort requests to these hosts only (`.example.com` = and subdomains).
 *   --allow-hosts <list>  extra hosts --block-third-party lets through.
 * The report's `blocked` field counts the requests stopped, per host.
 *
 * usage:
 *   ux-probe.mjs --site <origin> --pages </a/,/b/> [--out <file.json>] [--probes <module>]
 *                [--viewports mobile,tablet,desktop] [--links-out <file>] [--state <file>]
 *                (--viewports also takes widths, `360,1366`, or `mobile=360x780,desktop=1366x768`;
 *                 see bin/lib/viewports.mjs. Default 390 / 768 / 1440.)
 *                [--state-reset] [--page-timeout <s>] [--probe-timeout <s>]
 *                [--block-third-party] [--block-hosts <h1,h2>] [--allow-hosts <h1,h2>]
 *
 * exit 0 = ran (findings and unmeasured items are in the JSON), 2 = usage or no browser,
 * 3 = budget spent (launches or wall clock) — report what you have.
 */
import './lib/stdio-blocking.mjs';
import { readFileSync, writeFileSync, existsSync, mkdirSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { findBrowser } from './lib/browsers.mjs';
import thirdParty from './lib/third-party.cjs';
import { parseViewports } from './lib/viewports.mjs';

const USAGE = 'usage: ux-probe.mjs --site <origin> --pages </a/,/b/> [--out <file.json>] ' +
  '[--probes <module>] [--viewports mobile,tablet,desktop|360,1366|mobile=360x780] [--links-out <file>] [--state <file>] ' +
  '[--state-reset] [--page-timeout <s>] [--probe-timeout <s>] ' +
  '[--block-third-party] [--block-hosts <h1,h2>] [--allow-hosts <h1,h2>]';
const MAX_LAUNCHES = 3;
const MAX_ATTEMPTS = 2;
const WALL_CLOCK_MS = 15 * 60 * 1000;
// A state file older than this belongs to an earlier audit: the output directory is fixed per
// project and nothing rotates it, so without this every audit after the first starts spent.
const STALE_STATE_MS = 60 * 60 * 1000;
// The size of each viewport name for this run: the defaults, or what --viewports gave.
let VIEWPORTS = parseViewports('mobile,tablet,desktop').sizes;

function usage(msg, code = 2) {
  if (msg) process.stderr.write(`ux-probe: ${msg}\n`);
  if (code === 2) process.stderr.write(USAGE + '\n');
  process.exit(code);
}

function seconds(v, flag) {
  const n = Number(v);
  if (!Number.isFinite(n) || n <= 0) usage(`${flag} needs a positive number of seconds, got ${v}`);
  return n;
}

// A rejection is not always an Error: a probe can reject with a string, or with nothing.
function errMsg(e) {
  return String((e && e.message) || e).split('\n')[0];
}

function parseArgs(argv) {
  const o = { out: 'ux-probe.json', viewports: ['mobile', 'tablet', 'desktop'], pageTimeout: 45,
    probeTimeout: 15, stateReset: false };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    const next = () => { if (i + 1 >= argv.length) usage(`${a} needs a value`); return argv[++i]; };
    switch (a) {
      case '--site': o.site = next(); break;
      case '--pages': o.pages = next().split(',').map((s) => s.trim()).filter(Boolean); break;
      case '--out': o.out = next(); break;
      case '--probes': o.probes = next(); break;
      case '--viewports': o.viewports = next().split(',').map((s) => s.trim()).filter(Boolean); break;
      case '--links-out': o.linksOut = next(); break;
      case '--state': o.state = next(); break;
      case '--state-reset': o.stateReset = true; break;
      case '--page-timeout': o.pageTimeout = seconds(next(), a); break;
      case '--probe-timeout': o.probeTimeout = seconds(next(), a); break;
      case '--block-third-party': o.blockThirdParty = true; break;
      case '--block-hosts': o.blockHosts = thirdParty.parseHosts(next()); break;
      case '--allow-hosts': o.allowHosts = next(); break;
      case '-h': case '--help': process.stdout.write(USAGE + '\n'); process.exit(0);
      default: usage(`unknown argument ${a}`);
    }
  }
  if (!o.site) usage('--site is required');
  if (!o.pages?.length) usage('--pages is required');
  try { o.siteUrl = new URL(o.site); } catch { usage(`--site is not a URL: ${o.site}`); }
  try {
    const parsed = parseViewports(o.viewports);
    o.viewports = parsed.names;
    VIEWPORTS = parsed.sizes;
  } catch (e) { usage(e.message); }
  for (const p of o.pages) { try { new URL(p, o.siteUrl); } catch { usage(`--pages entry is not a URL or path: ${p}`); } }
  o.state = o.state || join(dirname(resolve(o.out)), 'ux-probe-state.json');
  if (o.blockThirdParty && o.blockHosts) usage('--block-third-party and --block-hosts are exclusive: one blocks all but a list, the other only a list');
  if (o.blockHosts && !o.blockHosts.length) usage('--block-hosts is empty');
  if (o.allowHosts && !o.blockThirdParty) usage('--allow-hosts only applies with --block-third-party');
  o.block = null;
  if (o.blockThirdParty) o.block = { allow: thirdParty.allowlistFor(o.site, o.allowHosts) };
  else if (o.blockHosts) o.block = { block: o.blockHosts };
  return o;
}

function readState(o) {
  const fresh = { started: Date.now(), launches: 0, probes: {} };
  if (o.stateReset || !existsSync(o.state)) return fresh;
  // Absent is a new audit; unreadable is not. Failing open would hand out a fresh budget.
  try { return { ...fresh, ...JSON.parse(readFileSync(o.state, 'utf8')) }; } catch (e) {
    usage(`state ${o.state} is unreadable (${errMsg(e)}); refusing to reset the budget, use --state-reset`);
  }
}

function writeState(o, s) {
  mkdirSync(dirname(resolve(o.state)), { recursive: true });
  writeFileSync(o.state, JSON.stringify(s, null, 2) + '\n');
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

/* Runs inside the page. Everything it returns is evidence: selectors, measured values. */
function domProbes(collectLinks) {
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
  const visible = (el) => {
    const r = el.getBoundingClientRect();
    const cs = getComputedStyle(el);
    return r.width > 0 && r.height > 0 && cs.visibility !== 'hidden' && cs.display !== 'none';
  };

  // UX-006: per text block, the longest line in characters. A Range's client rects are
  // one per line box; characters per line = line width x (chars / total width).
  // The cap counts blocks kept, not blocks seen: a mega-menu's short <li>s come first in
  // document order and would otherwise use it up and report "no long lines".
  const lineLength = [];
  let lineLengthTruncated = false;
  const BLOCKS = 'p, li, dd, blockquote, figcaption';
  for (const el of document.querySelectorAll(BLOCKS)) {
    if (lineLength.length >= 300) { lineLengthTruncated = true; break; }
    // Only the block's own text: one that holds other blocks (a card in an <li>, a bullet with a
    // sub-list) would add up columns that sit side by side, and those are measured themselves.
    const own = [];
    const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
    for (let n = walker.nextNode(); n; n = walker.nextNode()) if (n.parentElement.closest(BLOCKS) === el) own.push(n);
    const text = own.map((n) => n.data).join('').replace(/\s+/g, ' ').trim();
    if (text.length < 60 || !visible(el)) continue;
    // A menu entry is not a line of reading.
    if (el.tagName !== 'P' && el.closest('nav, [role="navigation"]')) continue;
    // Text nodes only: a Range over the element also returns the boxes of inline elements
    // (a link, a <strong>), which would count their width twice on their line.
    const lines = new Map();
    const range = document.createRange();
    for (const n of own) {
      range.selectNodeContents(n);
      for (const r of range.getClientRects()) {
        if (r.width > 1) lines.set(Math.round(r.top), (lines.get(Math.round(r.top)) || 0) + r.width);
      }
    }
    const widths = [...lines.values()];
    const total = widths.reduce((a, b) => a + b, 0);
    if (!total) continue;
    const longest = Math.round((Math.max(...widths) * text.length) / total);
    lineLength.push({ selector: path(el), longestLineChars: longest, lines: widths.length });
  }
  lineLength.sort((a, b) => b.longestLineChars - a.longestLineChars);

  // UX-008: the menu item of the page being viewed must be drawn unlike the others of its list.
  // Closed menus are measured too, without a click: display:none is lifted while the styles are
  // read, because a transform computes to `none` inside it.
  //
  // Only what reaches the screen counts: a bold `li` whose link sets its own weight, or a line
  // colour with no line, is a rule that marks nothing. So text is read where the text is, and a
  // shape's fill on the shape.
  const TEXT = ['color', 'fontWeight', 'fontStyle', 'fontSize', 'fontFamily', 'textTransform', 'letterSpacing',
    'textShadow', 'webkitTextStrokeWidth'];
  const LINE = ['textDecorationLine', 'textDecorationColor', 'textDecorationStyle', 'textDecorationThickness', 'textUnderlineOffset'];
  const IMAGE = ['backgroundImage', 'backgroundSize', 'backgroundPosition'];
  const ALWAYS = ['backgroundColor', 'boxShadow', 'filter', 'clipPath', 'opacity'];
  const SHAPES = 'path, circle, rect, ellipse, line, polyline, polygon, text, use';
  // Lengths are reduced to zero or not, and a transform to its scale and rotation: a bar of
  // `width: 100%` or a shift of -50% differs between two labels without marking either.
  const paint = (el, pseudo, box, shown) => {
    const cs = getComputedStyle(el, pseudo);
    if (pseudo && (cs.content === 'none' || cs.content === 'normal')) return null;
    const out = {};
    const take = (props) => { for (const k of props) out[k] = cs[k]; };
    // Hidden inside the item, not with it: a closed drawer hides the list, or each item, by `visibility`.
    const hidden = cs.display === 'none' || cs.visibility !== shown;
    if (box) out.box = [hidden, parseFloat(cs.width) === 0, parseFloat(cs.height) === 0].join();
    if (hidden) return out;
    const written = pseudo ? !/^(""|'')/.test(cs.content)
      : [...el.childNodes].some((n) => n.nodeType === Node.TEXT_NODE && n.data.trim());
    const border = (e) => (parseFloat(cs[`border${e}Width`]) > 0 ? `${cs[`border${e}Width`]} ${cs[`border${e}Color`]}` : 'absent');
    const borders = ['Top', 'Right', 'Bottom', 'Left'].map((e) => [`border${e}`, border(e)]);
    const outline = cs.outlineStyle !== 'none' && parseFloat(cs.outlineWidth) > 0 ? cs.outlineColor : 'absent';
    // An empty pseudo-element with nothing on it is not there for the visitor.
    if (pseudo && !written && cs.backgroundColor === 'rgba(0, 0, 0, 0)' && cs.backgroundImage === 'none'
      && cs.boxShadow === 'none' && outline === 'absent' && borders.every(([, v]) => v === 'absent')) return null;
    const m = new DOMMatrix(cs.transform);
    out.turn = [m.a, m.b, m.c, m.d, cs.scale, cs.rotate].join();
    take(ALWAYS);
    if (cs.backgroundImage !== 'none') take(IMAGE);
    if (written) take(TEXT);
    if (cs.textDecorationLine !== 'none') take(LINE);
    if (!pseudo && el.matches(SHAPES)) take(['fill', 'stroke', 'strokeWidth']);
    for (const [k, v] of borders) out[k] = v;
    out.outline = outline;
    return out;
  };
  const wrappersOf = (a, list) => {
    const out = [];
    for (let n = a; n && n !== list; n = n.parentElement) out.push(n);
    return out;
  };
  // Every painted value of a menu item, keyed by its place in the item: `0` is the link, `1` its
  // parent, `0/i1` the first <i> of the link. The same key in two items is the same part of both.
  const drawn = (a, list) => {
    const out = new Map();
    const shown = getComputedStyle(a).visibility;
    const put = (key, el, box) => {
      for (const pseudo of [null, '::before', '::after']) {
        const p = paint(el, pseudo, box || pseudo, shown);
        if (!p) { out.set(`${key}${pseudo}`, 'absent'); continue; }
        if (pseudo) out.set(`${key}${pseudo}`, 'present');
        for (const k in p) out.set(`${key}${pseudo || ''}.${k}`, p[k]);
      }
    };
    wrappersOf(a, list).forEach((n, i) => put(String(i), n, false));
    const walk = (el, key) => {
      const nth = {};
      for (const c of el.children) {
        const tag = c.localName;
        nth[tag] = (nth[tag] || 0) + 1;
        put(`${key}/${tag}${nth[tag]}`, c, true);
        walk(c, `${key}/${tag}${nth[tag]}`);
      }
    };
    walk(a, '0');
    return out;
  };
  // The state a site writes on its current item: the attribute, or a class such as
  // `current-menu-item` or `is-active`. Take it away and return the undo.
  const STATE = /(^|[-_])(current|active|selected)([-_]|$)/i;
  const parts = (a, list) => [...wrappersOf(a, list), ...a.querySelectorAll('*')];
  const unmark = (a, list, peers) => {
    const undo = [];
    const theirs = peers.map((p) => new Set(parts(p, list).flatMap((n) => [...n.classList])));
    for (const n of parts(a, list)) {
      const had = { class: n.getAttribute('class'), 'aria-current': n.getAttribute('aria-current') };
      // A class every other item carries (`link-active-style`) is not the state of this one.
      const drop = [...n.classList].filter((c) => STATE.test(c) && !theirs.every((s) => s.has(c)));
      if (!drop.length && had['aria-current'] === null) continue;
      n.classList.remove(...drop);
      n.removeAttribute('aria-current');
      undo.push(() => { for (const k in had) if (had[k] !== null) n.setAttribute(k, had[k]); });
    }
    return () => undo.forEach((f) => f());
  };
  // The item against its neighbours, part by part: true, false, or null when what differs can be
  // its structure or its place in the list as well as a mark.
  const unlikePeers = (a, list, peers) => {
    const own = drawn(a, list);
    const others = peers.map((p) => drawn(p, list));
    // A line or a picture only the item has is a difference, not a part with no counterpart.
    for (const o of [own, ...others]) {
      for (const key of [...o.keys()].filter((k) => k.endsWith('.opacity'))) {
        for (const k of ['textDecorationLine', 'backgroundImage']) {
          const other = key.replace('opacity', k);
          if (!o.has(other)) o.set(other, 'none');
        }
      }
    }
    const shape = (x) => wrappersOf(x, list).map((n) => [...n.children].map((c) => c.localName).join()).join('|');
    const row = (x) => wrappersOf(x, list).pop();
    const edge = !row(a).previousElementSibling || !row(a).nextElementSibling;
    const sameShape = peers.some((p) => shape(p) === shape(a));
    let unsure = false;
    for (const [key, value] of own) {
      const theirs = others.filter((o) => o.has(key)).map((o) => o.get(key));
      const usual = theirs.find((v) => theirs.filter((w) => w === v).length > theirs.length / 2);
      // Inside an icon a part has no counterpart to look for: two icons differ with no mark.
      const icon = /\/svg\d/.test(key);
      if (!theirs.length) {
        const detail = [...LINE, ...IMAGE].some((k) => key.endsWith(`.${k}`));
        unsure ||= !detail && !/\/svg\d+\//.test(key);
        continue;
      }
      if (value === usual || usual === undefined && theirs.includes(value)) continue;
      const oneSided = value === 'absent' || usual === 'absent';
      const picture = /\.backgroundImage$/.test(key) && /url\(/.test(`${value}${usual}`);
      const drawing = picture || icon && !/\/svg\d+\.opacity$/.test(key);
      // One neighbour cannot say which of the two is the special one.
      const alone = theirs.length === 1;
      if (alone || usual === undefined || theirs.includes(value) || drawing || oneSided && (edge || !sameShape)) unsure = true;
      else return true;
    }
    return unsure ? null : false;
  };
  // Lift display:none from an element's ancestors; returns the undo. Same task, so nothing paints.
  const reveal = (el) => {
    const undo = [];
    for (let n = el; n && n !== document.body; n = n.parentElement) {
      if (getComputedStyle(n).display !== 'none') continue;
      const had = n.hasAttribute('style');
      const was = [n.style.getPropertyValue('display'), n.style.getPropertyPriority('display')];
      n.style.setProperty('display', 'block', 'important');
      // Through n.style, not the attribute: a policy with no 'unsafe-inline' blocks the attribute.
      undo.push(() => {
        n.style.removeProperty('display');
        if (was[0]) n.style.setProperty('display', ...was);
        // Read first: Chromium writes the emptied attribute back when it is only removed.
        if (!had && n.getAttribute('style') !== null) n.removeAttribute('style');
      });
    }
    return () => undo.forEach((f) => f());
  };
  const samePage = (a) => {
    let u;
    try { u = new URL(a.href); } catch { return false; }
    const trim = (p) => p.replace(/\/+$/, '');
    return !a.getAttribute('href').includes('#') && u.origin === location.origin
      && trim(u.pathname) === trim(location.pathname) && u.search === location.search;
  };
  const openerOf = (el) => {
    for (let n = el; n; n = n.parentElement) {
      const c = n.id && [...document.querySelectorAll(`[aria-controls~="${CSS.escape(n.id)}"]`)].find(visible);
      if (c) return path(c);
    }
    return null;
  };
  // A language switcher, a breadcrumb and a footer list are not the menu that says where you are.
  // The class has to name the element itself: `has-breadcrumbs` on the body or on the header says
  // the page has one somewhere, and must not discard its menus.
  const isCrumbs = (n) => /breadcrumb/i.test(n.getAttribute('aria-label') || '')
    || !n.matches('html, body, header') && [...n.classList].some((c) => /crumbs?([-_]|$)/i.test(c) && !/(has|with|no|show|hide)[-_]?(bread)?crumb/i.test(c));
  const notMenu = (a) => {
    if (a.closest('footer, [role="contentinfo"]')) return true;
    for (let n = a; n; n = n.parentElement) if (isCrumbs(n)) return true;
    return false;
  };
  // With a transition, the colour read right after a class is removed is still the old one.
  const still = new CSSStyleSheet();
  const menus = ['nav', 'header', '[role="navigation"]'];
  still.replaceSync(`${menus.flatMap((m) => ['', '::before', '::after'].map((e) => `${m} *${e}`)).join()} { transition: none !important; }`);
  const sheets = [...document.adoptedStyleSheets];
  document.adoptedStyleSheets = [...sheets, still];
  const navCurrent = [];
  for (const a of document.querySelectorAll('nav a[href], header a[href], [role="navigation"] a[href]')) {
    if (navCurrent.length >= 50) break;
    if (!samePage(a) || a.hreflang || notMenu(a) || !a.textContent.trim()) continue;
    const list = a.closest('ul, ol, [role="menu"]') || a.parentElement;
    // A sub-list has its own look, so only links of this same list are compared.
    const peers = [...list.querySelectorAll('a[href]')]
      .filter((p) => !samePage(p) && p.textContent.trim() && (p.closest('ul, ol, [role="menu"]') || p.parentElement) === list);
    if (!peers.length) continue;
    const seen = visible(a);
    const opener = seen ? null : openerOf(a);
    const close = reveal(list);
    // First without the state the site wrote on the item: if the drawing changes, that is the mark.
    // If not, a class on the body can still draw it, and only the neighbours tell.
    const asSeen = JSON.stringify([...drawn(a, list)]);
    const restore = unmark(a, list, peers);
    const bare = JSON.stringify([...drawn(a, list)]);
    restore();
    const marked = bare !== asSeen || unlikePeers(a, list, peers);
    close();
    navCurrent.push({ menu: path(list), text: a.textContent.trim().slice(0, 40), ariaCurrent: a.getAttribute('aria-current'),
      marked, peers: peers.length, visible: seen, opener });
  }
  // Settle the restored styles before transitions are allowed again, or the undo would animate.
  // Element by element: Chromium settles only the one that is read.
  for (const n of document.querySelectorAll(menus.map((m) => `${m} *`).join())) {
    for (const pseudo of [null, '::before', '::after']) void getComputedStyle(n, pseudo).color;
  }
  document.adoptedStyleSheets = sheets;

  // UX-009: action elements that sit side by side (same parent) closer than 8px.
  // Capped: the pairwise scan below is O(n^2), and a gallery or mega-menu can carry thousands.
  const actions = [...document.querySelectorAll('button, [role="button"], input[type="submit"], input[type="button"], a')]
    .filter((el) => {
      if (!visible(el)) return false;
      if (el.tagName !== 'A') return true;
      const cs = getComputedStyle(el);
      return cs.backgroundColor !== 'rgba(0, 0, 0, 0)' || parseFloat(cs.borderTopWidth) > 0
        || parseFloat(cs.paddingTop) >= 6;
    }).slice(0, 400);
  const actionGaps = [];
  for (let i = 0; i < actions.length; i++) {
    for (let j = i + 1; j < actions.length; j++) {
      const a = actions[i], b = actions[j];
      if (a.parentElement !== b.parentElement && a.parentElement?.parentElement !== b.parentElement?.parentElement) continue;
      const ra = a.getBoundingClientRect(), rb = b.getBoundingClientRect();
      const dx = Math.max(0, Math.max(ra.left, rb.left) - Math.min(ra.right, rb.right));
      const dy = Math.max(0, Math.max(ra.top, rb.top) - Math.min(ra.bottom, rb.bottom));
      const overlapX = dx === 0, overlapY = dy === 0;
      if (!overlapX && !overlapY) continue;
      const gap = overlapY ? dx : dy;
      if (gap < 8 && actionGaps.length < 50) actionGaps.push({ a: path(a), b: path(b), gapPx: Math.round(gap * 10) / 10 });
    }
  }

  // UX-018: an in-text link must differ from its text at rest, not only on hover. Only a
  // link that is neither underlined nor differs in colour or weight is a finding; links in
  // navigation, header and footer are not in-text and are skipped, and so are a card's title
  // (the link is the whole heading), an icon (no text to read as text) and a button.
  const clear = (c) => c === 'transparent' || /^rgba\(.*, 0\)$/.test(c);
  const behind = (el) => {
    for (let n = el; n; n = n.parentElement) {
      const c = getComputedStyle(n).backgroundColor;
      if (!clear(c)) return c;
    }
    return 'rgb(255, 255, 255)';
  };
  const drawnAsButton = (a) => {
    if (parseFloat(getComputedStyle(a).borderTopWidth) > 0) return true;
    const page = behind(a.parentElement);
    return [a, ...a.querySelectorAll('*')].some((n) => {
      const c = getComputedStyle(n).backgroundColor;
      return !clear(c) && c !== page && visible(n);
    });
  };
  // Text in display:none, or clipped to a 1px box for a screen reader, is not seen.
  const showsText = (a) => {
    const walker = document.createTreeWalker(a, NodeFilter.SHOW_TEXT);
    for (let n = walker.nextNode(); n; n = walker.nextNode()) {
      const r = n.parentElement.getBoundingClientRect();
      if (n.data.trim() && visible(n.parentElement) && r.width > 2 && r.height > 2) return true;
    }
    return false;
  };
  const wholeHeading = (a) => {
    const h = a.closest('h1, h2, h3, h4, h5, h6');
    return h && h.textContent.trim() === a.textContent.trim();
  };
  const linkStyle = [];
  let linkStyleTruncated = false;
  for (const a of document.querySelectorAll('p a, li a, dd a, td a')) {
    if (a.closest('nav, header, footer, [role="navigation"]') || !a.parentElement || !visible(a)) continue;
    const cs = getComputedStyle(a), ps = getComputedStyle(a.parentElement);
    const underline = cs.textDecorationLine.includes('underline') || parseFloat(cs.borderBottomWidth) > 0;
    if (underline || cs.color !== ps.color || cs.fontWeight !== ps.fontWeight) continue;
    if (!showsText(a) || wholeHeading(a) || drawnAsButton(a)) continue;
    if (linkStyle.length >= 50) { linkStyleTruncated = true; break; }
    linkStyle.push({ selector: path(a), text: a.textContent.trim().slice(0, 40) });
  }

  // UX-019: an image link needs an accessible name from somewhere.
  const imageLinks = [];
  for (const a of document.querySelectorAll('a')) {
    const img = a.querySelector('img');
    if (!img) continue;
    const named = (img.getAttribute('alt') || '').trim() || (a.getAttribute('aria-label') || '').trim()
      || (a.getAttribute('title') || '').trim() || (a.textContent || '').trim();
    if (!named) imageLinks.push({ selector: path(a), href: a.getAttribute('href') });
  }

  // UX-001: a required field whose label shows no marker. `required`/aria-required tell a
  // screen reader; a sighted user needs a visible mark or the word.
  const required = [];
  for (const f of document.querySelectorAll('input, select, textarea')) {
    if (!(f.required || f.getAttribute('aria-required') === 'true') || !visible(f)) continue;
    const label = (f.id && document.querySelector(`label[for="${CSS.escape(f.id)}"]`)) || f.closest('label');
    const text = label ? label.textContent : (f.getAttribute('placeholder') || '');
    const mark = /\*|required|obligatori|requerid/i;
    // The mark can sit in a caption that is not the <label>: an upload field whose <label> is the
    // button. Only aria-labelledby and label-like elements of the block that holds this field
    // alone are read, and only visible ones that are not an error message. The block ends at the
    // form or section: above it, a page with one field would offer every label-like text it has.
    const captions = (f.getAttribute('aria-labelledby') || '').split(/\s+/).filter(Boolean).map((id) => document.getElementById(id));
    let box = f.parentElement;
    const alone = (n) => n && n.tagName !== 'FORM' && n.querySelectorAll('input:not([type="hidden"]), select, textarea').length === 1;
    const ends = 'body, main, form, fieldset, section, article, dialog';
    while (alone(box) && alone(box.parentElement) && !box.parentElement.matches(ends)) box = box.parentElement;
    if (alone(box)) captions.push(...[...box.querySelectorAll('label, [class*="label" i], [id*="label" i]')]
      .filter((c) => {
        // An error class on a wrapper of the field is its state after validation, not a message.
        const error = c.closest('[role="alert"], [class*="error" i], [class*="invalid" i]');
        if (error && !error.contains(f)) return false;
        // "This field is required" is a sentence about the field; "CV (required)" is a mark.
        return c.textContent.includes('*') || !/\b(is|are|es|son)\s+(required|obligatori|requerid)/i.test(c.textContent);
      }));
    const marked = mark.test(text || '') || captions.some((c) => c && visible(c) && mark.test(c.textContent));
    // Controls hidden by CSS count too: a later step or a conditional field may well be optional.
    const onlyField = !!f.form && [...f.form.elements].filter((c) => c.matches('select, textarea, input')
      && !['hidden', 'submit', 'button', 'reset', 'image'].includes(c.type)).length === 1;
    required.push({ selector: path(f), name: f.name || f.id, label: (text || '').trim().slice(0, 60), marked, only_field: onlyField });
  }

  const links = [];
  if (collectLinks) {
    const seen = new Set();
    for (const a of document.querySelectorAll('a[href]')) {
      const raw = a.getAttribute('href').trim();
      const href = raw.startsWith('#') || /^[a-z][a-z0-9+.-]*:/i.test(raw) && !/^https?:/i.test(raw) ? raw : a.href;
      if (!seen.has(href)) { seen.add(href); links.push(href); }
    }
  }
  return { lineLength: lineLength.slice(0, 20), lineLengthTruncated, navCurrent, actionGaps, linkStyle, linkStyleTruncated,
    imageLinks, required, links };
}

function withTimeout(p, ms, what) {
  let t;
  return Promise.race([p, new Promise((_, rej) => { t = setTimeout(() => rej(new Error(`${what} timed out after ${ms / 1000}s`)), ms); })])
    .finally(() => clearTimeout(t));
}

async function main() {
  const o = parseArgs(process.argv.slice(2));
  let state = readState(o);
  if (Date.now() - state.started > STALE_STATE_MS) {
    process.stderr.write(`ux-probe: state ${o.state} started ${new Date(state.started).toISOString()}, `
      + 'over an hour ago, so it belongs to an earlier audit; starting a new budget\n');
    state = { started: Date.now(), launches: 0, probes: {} };
  }
  const elapsed = Date.now() - state.started;
  const deadline = state.started + WALL_CLOCK_MS;
  // Name the state file, so an exit 3 says which budget was spent.
  const from = `state ${o.state}, started ${new Date(state.started).toISOString()}`;
  if (state.launches >= MAX_LAUNCHES) {
    usage(`launch budget spent (${state.launches}/${MAX_LAUNCHES}; ${from}); report what you have, the rest is UNMEASURED (budget)`, 3);
  }
  if (elapsed > WALL_CLOCK_MS) {
    usage(`wall-clock budget spent (${Math.round(elapsed / 60000)} min of 15; ${from}); report what you have, the rest is UNMEASURED (budget)`, 3);
  }

  let probes = [];
  if (o.probes) {
    try {
      const mod = await import(pathToFileURL(resolve(o.probes)).href + `?t=${Date.now()}`);
      probes = Array.isArray(mod.default) ? mod.default : [];
    } catch (e) { usage(`cannot load --probes ${o.probes}: ${errMsg(e)}`); }
    for (const p of probes) if (!p || !p.id || typeof p.run !== 'function') usage('each site probe needs { id, run }');
  }

  const chromium = await loadChromium();
  if (!chromium) usage('playwright-core not found (set PLAYWRIGHT_CORE); nothing is installed', 2);
  const executablePath = findBrowser('chromium');
  if (!executablePath) usage('no existing Chromium found (set WP_BROWSER_CHROMIUM); nothing is downloaded', 2);

  // A launch is charged once a browser exists: one that never started measured nothing.
  let browser;
  try { browser = await chromium.launch({ executablePath }); }
  catch (e) { usage(`Chromium failed to launch: ${errMsg(e)}`); }
  state.launches += 1;
  writeState(o, state);
  const report = { site: o.site, launch: state.launches, maxLaunches: MAX_LAUNCHES,
    minutesUsed: Math.round(elapsed / 6000) / 10, complete: false, viewports: Object.fromEntries(o.viewports.map((v) => [v, VIEWPORTS[v]])), pages: [], probes: {} };
  const blocked = {};
  if (o.block) report.blocked = { mode: o.block.allow ? 'third-party' : 'hosts', list: o.block.allow || o.block.block, hosts: blocked };
  const linkRows = [];
  // The report is written however the run ends -- finished, thrown, or killed by a timeout --
  // so evidence already measured is never lost and an older probe.json never reads as this run.
  let flushed = false;
  const flush = () => {
    if (flushed) return;
    flushed = true;
    writeState(o, state);
    for (const [id, rec] of Object.entries(state.probes)) report.probes[id] = { errors: rec.errors.length, exhausted: rec.errors.length >= MAX_ATTEMPTS };
    if (o.probes) report.probesFile = o.probes;
    mkdirSync(dirname(resolve(o.out)), { recursive: true });
    writeFileSync(o.out, JSON.stringify(report, null, 2) + '\n');
    // An empty collection (a run scoped to mobile/tablet) must not truncate an earlier run's evidence.
    if (o.linksOut && linkRows.length) {
      mkdirSync(dirname(resolve(o.linksOut)), { recursive: true });
      writeFileSync(o.linksOut, [...new Set(linkRows)].join('\n') + '\n');
    }
  };
  for (const sig of ['SIGTERM', 'SIGINT']) {
    process.on(sig, () => { try { flush(); } finally { process.exit(sig === 'SIGTERM' ? 143 : 130); } });
  }
  // Only the budget clock checked here: a run that starts at minute 14 must stop at 15.
  // A page view or probe skipped for time makes the run incomplete even though the loop ends normally.
  let budgetCut = false;
  const pastDeadline = () => (Date.now() > deadline ? (budgetCut = true) : false);
  const samePage = (a, b) => a.split('#')[0] === b.split('#')[0];
  try {
    for (const vp of o.viewports) {
      const context = await browser.newContext({ viewport: VIEWPORTS[vp] });
      if (o.block) {
        await context.route('**/*', (route) => {
          const u = route.request().url();
          if (!thirdParty.isBlocked(u, o.block)) return route.continue();
          const h = new URL(u).hostname;
          blocked[h] = (blocked[h] || 0) + 1;
          return route.abort('blockedbyclient');
        });
      }
      const page = await context.newPage();
      for (const p of o.pages) {
        const url = new URL(p, o.siteUrl).href;
        const entry = { path: p, viewport: vp };
        if (pastDeadline()) {
          entry.verdict = 'unmeasured';
          entry.reason = 'budget';
          report.pages.push(entry);
          continue;
        }
        const t0 = Date.now();
        let landed = url;
        // Load and settle the same way every time: `landed` is read after the settle, so a
        // reload compared against it must settle too, or a client-side redirect reads as a move.
        const load = async () => {
          const res = await page.goto(url, { waitUntil: 'load', timeout: o.pageTimeout * 1000 });
          await page.waitForTimeout(500);
          return res;
        };
        try {
          const res = await load();
          // Where the page settled after redirects (`/` -> `/es/`, http -> https): a probe is
          // judged against this, or every probe on a redirecting URL would read as having left.
          landed = page.url();
          entry.status = res ? res.status() : null;
          entry.loadMs = Date.now() - t0;
          try {
            entry.dom = await withTimeout(page.evaluate(domProbes, vp === 'desktop' || o.viewports.length === 1),
              o.pageTimeout * 1000, 'DOM probes');
          } catch (e) {
            entry.dom = { verdict: 'unmeasured', reason: errMsg(e) };
            report.pages.push(entry);
            continue;
          }
          if (entry.dom.links.length) for (const h of entry.dom.links) linkRows.push(`${h}\t${url}`);
          entry.dom.linkCount = entry.dom.links.length;
          delete entry.dom.links;
        } catch (e) {
          entry.error = errMsg(e);
          report.pages.push(entry);
          continue;
        }
        entry.site = {};
        // Every probe after `probe` on this page view is recorded unmeasured with `reason`.
        const skipRest = (probe, reason) => {
          const idx = probes.indexOf(probe);
          for (let k = idx + 1; k < probes.length; k++) {
            const remaining = probes[k];
            if (remaining.viewports && !remaining.viewports.includes(vp)) continue;
            entry.site[remaining.id] = { verdict: 'unmeasured', criterion: remaining.criterion || null, reason };
          }
        };
        // Put the page back where it first settled. A reload that settles elsewhere -- a
        // language or session cookie the probe set changes the redirect -- would have the
        // remaining probes measure another page under this path, so it stops them instead.
        // Returns false when the caller must stop the probe loop.
        const restore = async (probe) => {
          try { await load(); }
          catch (e2) {
            entry.error = `page not restored after probe ${probe.id}: ${errMsg(e2)}`;
            skipRest(probe, `page not restored after ${probe.id}`);
            return false;
          }
          if (!samePage(page.url(), landed)) {
            entry.error = `after probe ${probe.id} the page reloads to ${page.url()}, not ${landed}`;
            skipRest(probe, `page restored to ${page.url()} after ${probe.id}, not ${landed}`);
            return false;
          }
          return true;
        };
        for (const probe of probes) {
          if (probe.viewports && !probe.viewports.includes(vp)) continue;
          if (pastDeadline()) {
            entry.site[probe.id] = { verdict: 'unmeasured', criterion: probe.criterion || null, reason: 'budget' };
            continue;
          }
          const rec = state.probes[probe.id] || { errors: [] };
          if (rec.errors.length >= MAX_ATTEMPTS) {
            entry.site[probe.id] = { verdict: 'unmeasured', criterion: probe.criterion || null,
              reason: `attempt limit reached (${MAX_ATTEMPTS})`, tried: rec.errors };
            continue;
          }
          try {
            const value = await withTimeout(probe.run({ page, url, path: p, viewport: vp }),
              o.probeTimeout * 1000, `probe ${probe.id}`);
            entry.site[probe.id] = { criterion: probe.criterion || null, value };
            // A probe must leave the page on `url`; one that navigated away would have every
            // later probe measure the wrong page under this path, so it is recorded and undone.
            if (!samePage(page.url(), landed)) {
              entry.site[probe.id].leftPage = page.url();
              if (!(await restore(probe))) break;
            }
          } catch (e) {
            const err = { run: state.launches, page: p, viewport: vp, error: errMsg(e),
              source: String(probe.run).slice(0, 300) };
            // One attempt per run, however many page views it failed on: the budget is
            // about how many times the agent may rewrite a probe, not how many pages exist.
            if (!rec.errors.some((x) => x.run === state.launches)) rec.errors.push(err);
            state.probes[probe.id] = rec;
            entry.site[probe.id] = { criterion: probe.criterion || null, verdict: 'error', error: err.error,
              attemptsLeft: Math.max(0, MAX_ATTEMPTS - rec.errors.length) };
            // The failed probe may still be driving the page; put it back on this URL so the
            // next probe does not measure wherever the runaway one left it.
            if (!(await restore(probe))) break;
          }
        }
        report.pages.push(entry);
      }
      await context.close();
    }
    report.complete = !budgetCut;
  } finally {
    // A crashed browser must not mask the error that crashed it, nor stop the report.
    try { await browser.close(); } catch { /* already gone */ }
    flush();
  }
  process.stderr.write(`ux-probe: launch ${state.launches}/${MAX_LAUNCHES}, ${report.pages.length} page views, report ${o.out}\n`);
}

main().catch((e) => { process.stderr.write(`ux-probe: ${e.stack || e}\n`); process.exit(1); });
