#!/usr/bin/env node
/**
 * head-sweep.mjs: title, meta description, H1 and breadcrumb of every URL in the sitemap, as served.
 *
 * The SEO audit used to read these from the database, for posts and pages only. Measured on a
 * real bilingual site of 122 URLs: 18 descriptions over the limit came from the excerpt, which
 * the SEO plugin prints when no description is stored, so no query could see them; custom post
 * types and archives were never examined; title lengths were counted without the site name the
 * plugin appends; and two archives shipped with the plugin's default "<Type> Archive" title in
 * both languages. All of it is plain in the served <head>.
 *
 *   - the population is the sitemap: the index is followed to its child sitemaps, and every URL
 *     on the site's own host is requested. What could not be read is listed in `missed`, never
 *     dropped, because a count over part of the population cannot close a finding;
 *   - at most 4 requests in flight, whatever --concurrency asks for;
 *   - --delay-ms, --stop-on-block and --budget work as in link-sweep.mjs: the first two run
 *     one worker, for a production host behind a WAF;
 *   - redirects of a page are not followed: a sitemap URL that redirects is `missed`;
 *   - titles and descriptions are counted in characters after decoding entities;
 *   - the breadcrumb is compared with the page's own URL and with its BreadcrumbList (SEO-073). A
 *     trail in another URL space (`/category/news/` over `/blog/post/`) is not a disagreement: only
 *     one that leaves the branch the URL is in, when the URL's own parent is a page of the site.
 *
 * Output: JSON on stdout, `{ summary, measurements, checks_executed, findings, pages }`.
 * `measurements`, `checks_executed` and `findings` follow the report contract in
 * skills/wp-audit-standards/SKILL.md: copy them into the agent's report as they are. There is
 * one finding per URL and check, so a partial fix closes the URLs it fixed and no others.
 *
 * usage:
 *   head-sweep.mjs --site <origin> [--sitemap <url> | --urls <file>] [--concurrency <1-4>] [--max <n>]
 *                  [--timeout <s>] [--budget <s>] [--insecure] [--delay-ms <n>] [--stop-on-block]
 *
 * --urls reads one URL per line instead of a sitemap, for a site that has none (SEO-026); the
 * population is then named `url-list`.
 *
 * exit 0 = no findings, 1 = findings, 2 = could not measure (no sitemap, or no page answered),
 * 3 = crash, 4 = --stop-on-block stopped it (the JSON is still printed), 64 = usage.
 */
import './lib/stdio-blocking.mjs';
import { readFileSync } from 'node:fs';

const USAGE = 'usage: head-sweep.mjs --site <origin> [--sitemap <url> | --urls <file>] [--concurrency <1-4>] [--max <n>] ' +
  '[--timeout <s>] [--budget <s>] [--insecure] [--delay-ms <n>] [--stop-on-block]';
const MAX_CONCURRENCY = 4;
const MAX_REDIRECTS = 3;
const UA = 'claude-wp-builder-head-sweep';
const TITLE_MAX = 60;
const DESC_MAX = 160;
const DESC_MIN = 70;

function usage(msg) {
  process.stderr.write(`head-sweep: ${msg}\n${USAGE}\n`);
  process.exit(64);
}

function parseArgs(argv) {
  const o = { concurrency: MAX_CONCURRENCY, max: 0, timeout: 30, budget: 600, delayMs: 0, stopOnBlock: false, insecure: false };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    const next = () => { if (i + 1 >= argv.length) usage(`${a} needs a value`); return argv[++i]; };
    const num = () => {
      const n = Number(next());
      if (!Number.isFinite(n) || n < 0) usage(`${a} needs a non-negative number`);
      return n;
    };
    switch (a) {
      case '--site': o.site = next(); break;
      case '--sitemap': o.sitemap = next(); break;
      case '--urls': o.urls = next(); break;
      case '--concurrency': o.concurrency = num(); break;
      case '--max': o.max = Math.floor(num()); break;
      case '--timeout': o.timeout = num(); break;
      case '--budget': o.budget = num(); break;
      case '--delay-ms': o.delayMs = Math.floor(num()); break;
      case '--stop-on-block': o.stopOnBlock = true; break;
      case '--insecure': o.insecure = true; break;
      case '-h': case '--help': process.stdout.write(USAGE + '\n'); process.exit(0);
      default: usage(`unknown argument ${a}`);
    }
  }
  if (!o.site) usage('--site is required');
  try { o.siteUrl = new URL(o.site); } catch { usage(`--site is not a URL: ${o.site}`); }
  if (!/^https?:$/.test(o.siteUrl.protocol)) usage(`--site is not http(s): ${o.site}`);
  if (o.sitemap && o.urls) usage('--sitemap and --urls are exclusive');
  if (o.urls) {
    try { o.urlList = readFileSync(o.urls, 'utf8').split(/\r?\n/).map((l) => l.trim()).filter(Boolean); }
    catch (e) { usage(`cannot read ${o.urls}: ${e.message}`); }
  }
  o.population = o.urls ? 'url-list' : 'sitemap';
  if (o.sitemap) {
    let u;
    try { u = new URL(o.sitemap, o.siteUrl); } catch { usage(`--sitemap is not a URL: ${o.sitemap}`); }
    if (!sameHost(o, u)) usage('--sitemap must be on the --site host');
    o.sitemap = u.href;
  }
  o.concurrency = Math.min(Math.max(1, Math.floor(o.concurrency)), MAX_CONCURRENCY);
  // A request in flight cannot be recalled when another meets a block, and N workers would
  // divide the delay by N.
  if (o.stopOnBlock || o.delayMs > 0) o.concurrency = 1;
  return o;
}

const bareHost = (h) => String(h || '').toLowerCase().replace(/^www\./, '');
function sameHost(o, u) {
  return /^https?:$/.test(u.protocol) && bareHost(u.hostname) === bareHost(o.siteUrl.hostname);
}

const NAMED = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ', ndash: '–', mdash: '—', hellip: '…',
  laquo: '«', raquo: '»', lsquo: '‘', rsquo: '’', ldquo: '“', rdquo: '”', middot: '·', bull: '•', copy: '©', reg: '®', trade: '™' };
function decode(text) {
  return text.replace(/&(?:#(\d+)|#x([0-9a-f]+)|([a-z]+));/gi, (all, dec, hex, name) => {
    if (name) return NAMED[name] ?? NAMED[name.toLowerCase()] ?? all;
    const n = parseInt(dec ?? hex, dec ? 10 : 16);
    return n > 0 && n <= 0x10ffff ? String.fromCodePoint(n) : all;
  });
}
const clean = (text) => decode(text).replace(/\s+/g, ' ').trim();
const length = (text) => [...text].length;

// Attributes of one start tag, in any order and any quoting.
function attrs(tag) {
  const out = {};
  for (const m of tag.matchAll(/([^\s"'<>/=]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?/g)) {
    const key = m[1].toLowerCase();
    if (!(key in out)) out[key] = m[2] ?? m[3] ?? m[4] ?? '';
  }
  return out;
}
// The end of a start tag is the first `>` outside quotes: a description may contain one.
const startTags = (html, name) => [...html.matchAll(new RegExp(`<${name}\\b((?:"[^"]*"|'[^']*'|[^"'>])*)>`, 'gi'))];

// The path of a link without its trailing slash, or null when it leaves the site or the page.
function sitePath(o, href, base) {
  if (!href || href.startsWith('#')) return null;
  try { const u = new URL(decode(href).trim(), base); return sameHost(o, u) ? u.pathname.replace(/\/+$/, '') : null; } catch { return null; }
}

// A class or id word that names a trail. `has-breadcrumbs` and `breadcrumb-area` name a wrapper.
const TRAIL = /^(?!(?:has|with|no)[-_])(?:.*[-_])?(?:breadcrumbs?|crumbs|migas|ariane|brotkrumen)$/i;
// The links of the visible trail, in order. Null when the page shows none.
function visibleTrail(o, body, url) {
  for (const m of body.matchAll(/<(nav|ol|ul|div|p|section)\b((?:"[^"]*"|'[^']*'|[^"'>])*)>/gi)) {
    const a = attrs(m[2]);
    if (!/^(?:breadcrumbs?|migas de pan)$/i.test((a['aria-label'] || '').trim())
      && !`${a.class || ''} ${a.id || ''}`.split(/\s+/).some((word) => TRAIL.test(word))) continue;
    // The element ends where its own tag name balances.
    const tags = new RegExp(`<(/?)${m[1]}\\b(?:"[^"]*"|'[^']*'|[^"'>])*>`, 'gi');
    tags.lastIndex = m.index;
    let depth = 0;
    let end = body.length;
    for (let t; (t = tags.exec(body));) {
      depth += t[1] ? -1 : 1;
      if (depth === 0) { end = t.index; break; }
    }
    const inner = body.slice(m.index, end);
    if (/<(?:main|article|footer)\b/i.test(inner)) continue;
    const links = startTags(inner, 'a').map((l) => sitePath(o, attrs(l[1]).href, url)).filter((p) => p !== null);
    if (links.length) return links;
  }
  return null;
}

// Every BreadcrumbList of the page's JSON-LD, as paths in `position` order.
function schemaTrails(o, source, url) {
  const trails = [];
  const walk = (node) => {
    if (Array.isArray(node)) { node.forEach(walk); return; }
    if (!node || typeof node !== 'object') return;
    if ([].concat(node['@type']).includes('BreadcrumbList')) {
      const items = [].concat(node.itemListElement ?? []).filter((i) => i && typeof i === 'object')
        .sort((a, b) => Number(a.position) - Number(b.position));
      trails.push(items.map(({ item }) => sitePath(o, typeof item === 'string' ? item : item?.['@id'] || item?.url, url)).filter((p) => p !== null));
      return;
    }
    Object.values(node).forEach(walk);
  };
  for (const m of source.replace(/<!--[\s\S]*?-->/g, '').matchAll(/<script\b((?:"[^"]*"|'[^']*'|[^"'>])*)>([\s\S]*?)<\/script\s*>/gi)) {
    if (!/^application\/ld\+json/i.test(attrs(m[1]).type || '')) continue;
    try { walk(JSON.parse(m[2])); } catch { /* invalid JSON-LD is another check's finding */ }
  }
  return trails;
}

function readPage(source) {
  const html = source.replace(/<!--[\s\S]*?-->/g, '').replace(/<(script|style|template|noscript)\b[\s\S]*?<\/\1\s*>/gi, '');
  // An inline SVG in the body has a <title> too, so the document's is read from the head only.
  const cut = html.search(/<\/head\s*>|<body\b/i);
  const head = cut < 0 ? html : html.slice(0, cut);
  const body = cut < 0 ? html : html.slice(cut);
  const title = /<title\b[^>]*>([\s\S]*?)<\/title\s*>/i.exec(head);
  const descriptions = startTags(head, 'meta').map((m) => attrs(m[1]))
    .filter((a) => (a.name || '').toLowerCase() === 'description').map((a) => clean(a.content || ''));
  const htmlTag = startTags(html, 'html')[0];
  const h1 = [...body.matchAll(/<h1\b(?:"[^"]*"|'[^']*'|[^"'>])*>([\s\S]*?)<\/h1\s*>/gi)].map((m) => clean(
    m[1].replace(/<img\b((?:"[^"]*"|'[^']*'|[^"'>])*)>/gi, (all, a) => ` ${attrs(a).alt || ''} `).replace(/<[^>]+>/g, ' '),
  ));
  return {
    lang: htmlTag ? (attrs(htmlTag[1]).lang || '').toLowerCase() : '',
    title: title ? clean(title[1]) : '',
    description: descriptions.find(Boolean) || '',
    h1,
  };
}

// The crumb above the page, on screen and in the schema. The page's own crumb is not above it.
function readTrail(o, source, url) {
  const body = source.replace(/<!--[\s\S]*?-->/g, '').replace(/<(script|style|template|noscript)\b[\s\S]*?<\/\1\s*>/gi, '');
  const self = sitePath(o, url, url);
  const parent = (trail) => trail.filter((p) => p !== self).at(-1);
  const seen = visibleTrail(o, body, url);
  return { crumb_parent: seen ? parent(seen) ?? null : null,
    schema_parents: schemaTrails(o, source, url).map(parent).filter((p) => p !== undefined) };
}

// What an SEO plugin prints for a post type archive nobody wrote a title for.
const DEFAULT_ARCHIVE = /\S Archives?(?: Page \d+(?: of \d+)?)?(?:\s*[-–—|•·»:~]|$)/;

async function get(o, url, deadline, { follow = false } = {}) {
  let current = url;
  for (let hop = 0; ; hop++) {
    const left = deadline - Date.now();
    if (left <= 0) return { reason: 'budget exhausted' };
    try {
      const res = await fetch(current, { redirect: 'manual', headers: { 'user-agent': UA },
        signal: AbortSignal.timeout(Math.min(o.timeout * 1000, left)) });
      if (res.status >= 300 && res.status < 400 && follow && hop < MAX_REDIRECTS) {
        await res.body?.cancel();
        const to = new URL(res.headers.get('location') || '', current);
        if (!sameHost(o, to)) return { status: res.status, reason: `redirects to another host (${to.hostname})` };
        current = to.href;
        continue;
      }
      const body = await res.text();
      const waf = res.status === 429 || ([403, 503].includes(res.status)
        && !/challenge/i.test(res.headers.get('cf-mitigated') || '')
        && /mod_?security|crowdsec|captcha|request blocked|access denied by/i.test(body));
      if (res.status !== 200) return { status: res.status, reason: `HTTP ${res.status}`, blocked: waf };
      return { status: 200, body };
    } catch (e) {
      if (e.name === 'TimeoutError') return { reason: Date.now() >= deadline ? 'budget exhausted' : `timeout after ${o.timeout}s` };
      const code = e.cause?.code || e.code || e.name;
      return { reason: `request failed: ${code}`, blocked: code === 'ECONNREFUSED' || code === 'ECONNRESET' };
    }
  }
}

const locs = (xml, tag) => [...xml.matchAll(new RegExp(`<${tag}\\b[^>]*>([\\s\\S]*?)</${tag}>`, 'gi'))]
  .map((m) => /<loc\b[^>]*>\s*(?:<!\[CDATA\[)?([\s\S]*?)(?:\]\]>)?\s*<\/loc>/i.exec(m[1]))
  .filter(Boolean).map((m) => decode(m[1].trim()));

const pathOf = (url) => { const u = new URL(url); return u.pathname + u.search; };

async function main() {
  const o = parseArgs(process.argv.slice(2));
  if (o.insecure) process.env.NODE_TLS_REJECT_UNAUTHORIZED = '0';
  const deadline = Date.now() + o.budget * 1000;
  const pace = () => (o.delayMs > 0 ? new Promise((r) => setTimeout(r, o.delayMs)) : null);
  const missed = [];
  let blocked = null;
  let sent = 0;
  const fetchOne = async (url, opts) => {
    if (blocked) return { reason: `not requested: ${blocked}` };
    if (sent++) await pace();
    const res = await get(o, url, deadline, opts);
    if (res.blocked && o.stopOnBlock) blocked = `the sweep stopped at a block on ${url}`;
    return res;
  };

  // --- the population: every page URL of the sitemap -------------------------------------
  const candidates = o.sitemap ? [o.sitemap]
    : ['/sitemap_index.xml', '/wp-sitemap.xml', '/sitemap.xml'].map((p) => new URL(p, o.siteUrl).href);
  const urls = new Set();
  const seen = new Set();
  const addPage = (loc) => {
    let u;
    try { u = new URL(loc, o.siteUrl); } catch { missed.push({ resource: `page:${loc}`, reason: 'not a URL' }); return; }
    if (sameHost(o, u)) urls.add(u.href);
    else if (!missed.some((m) => m.resource === `page:${u.href}`)) missed.push({ resource: `page:${u.href}`, reason: 'on another host: not requested' });
  };
  for (const url of o.urlList || []) addPage(url);
  let root = null;
  let why = '';
  for (const url of o.urls ? [] : candidates) {
    const res = await fetchOne(url, { follow: true });
    if (res.body && /<(?:sitemapindex|urlset)\b/i.test(res.body)) { root = { url, body: res.body }; break; }
    why = `${url}: ${res.reason || 'not a sitemap'}`;
  }
  if (!root && !o.urls) {
    process.stderr.write(`head-sweep: UNMEASURED: no sitemap could be read (${why})\n`);
    process.exit(blocked ? 4 : 2);
  }
  const queue = root ? [root] : [];
  if (root) seen.add(root.url);
  while (queue.length) {
    const map = queue.shift();
    if (!map.body) {
      const res = await fetchOne(map.url, { follow: true });
      if (!res.body || !/<(?:sitemapindex|urlset)\b/i.test(res.body)) {
        missed.push({ resource: `sitemap:${pathOf(map.url)}`, reason: res.reason || 'not a sitemap' });
        continue;
      }
      map.body = res.body;
    }
    for (const loc of locs(map.body, 'sitemap')) {
      let u;
      try { u = new URL(loc); } catch { missed.push({ resource: `sitemap:${loc}`, reason: 'not a URL' }); continue; }
      if (seen.has(u.href)) continue;
      seen.add(u.href);
      if (sameHost(o, u)) queue.push({ url: u.href });
      else missed.push({ resource: `sitemap:${u.href}`, reason: 'on another host: not requested' });
    }
    for (const loc of locs(map.body, 'url')) addPage(loc);
  }

  // --- the pages --------------------------------------------------------------------------
  const list = [...urls];
  const total = list.length + missed.length;
  const work = o.max > 0 ? list.slice(0, o.max) : list;
  for (const url of list.slice(work.length)) missed.push({ resource: `page:${pathOf(url)}`, reason: `over --max ${o.max}` });
  const pages = [];
  let next = 0;
  const worker = async () => {
    while (next < work.length) {
      const index = next++;
      const url = work[index];
      const res = await fetchOne(url);
      if (res.body === undefined) missed.push({ resource: `page:${pathOf(url)}`, reason: res.reason });
      else pages[index] = { url, resource: `page:${pathOf(url)}`, ...readPage(res.body), ...readTrail(o, res.body, url) };
    }
  };
  await Promise.all(Array.from({ length: Math.min(o.concurrency, work.length) }, worker));
  const read = pages.filter(Boolean);
  if (!read.length) {
    process.stderr.write(`head-sweep: UNMEASURED: none of ${total} URLs could be read (${missed[0]?.reason || 'empty list'})\n`);
    process.exit(blocked ? 4 : 2);
  }

  // --- the checks ------------------------------------------------------------------------
  const found = new Map(['SEO-023', 'SEO-035', 'SEO-036', 'SEO-037', 'SEO-070', 'SEO-071', 'SEO-072', 'SEO-073'].map((id) => [id, []]));
  const add = (check, severity, page, cause, message, fix, ownership = 'content') => found.get(check).push({
    check, status: 'FAIL', severity, ownership, resource: page.resource, message, fix,
    evidence: `GET ${page.url}`, root_cause: cause, auto_fixable: false });
  // Two languages may share a product name; two URLs of one language may not.
  const groups = (pick) => {
    const by = new Map();
    for (const p of read) {
      const text = pick(p);
      if (text) { const key = `${p.lang}\n${text}`; by.set(key, [...(by.get(key) || []), p]); }
    }
    return [...by.values()].filter((g) => g.length > 1);
  };
  for (const p of read) {
    const t = length(p.title);
    const d = length(p.description);
    if (!d) add('SEO-023', 'WARNING', p, 'missing-meta-description', 'No meta description in the served page', 'Write one for this URL');
    if (t > TITLE_MAX) add('SEO-035', 'WARNING', p, 'long-title', `Title of ${t} characters: ${p.title}`, `Shorten it to ${TITLE_MAX} characters, site name included`);
    if (d > DESC_MAX) add('SEO-036', 'WARNING', p, 'long-meta-description', `Description of ${d} characters`, `Write one of up to ${DESC_MAX}: a missing one is filled from the excerpt`);
    if (d && d < DESC_MIN) add('SEO-037', 'INFO', p, 'short-meta-description', `Description of ${d} characters`, `Write one of ${DESC_MIN} or more`);
    if (!t) add('SEO-071', 'WARNING', p, `default-title:${p.resource}`, 'No title in the served page', 'Write a title for this URL');
    else if (DEFAULT_ARCHIVE.test(p.title)) add('SEO-071', 'WARNING', p, `default-title:${p.resource}`, `Default archive title: ${p.title}`, 'Write a title for this archive in each language');
    if (p.h1.filter(Boolean).length !== 1) add('SEO-072', 'WARNING', p, `h1-count:${p.resource}`, `${p.h1.filter(Boolean).length} H1 with text in the served page`, 'Leave one H1 that names the subject of the page');
  }
  for (const [what, pick] of [['title', (p) => p.title], ['description', (p) => p.description]]) {
    for (const g of groups(pick)) {
      for (const p of g) add('SEO-070', 'WARNING', p, `duplicate-${what}:${g[0].resource}`, `Same ${what} as ${g.length - 1} other URL(s): ${pick(p)}`, `Give each URL its own ${what}`);
    }
  }
  for (const g of groups((p) => (p.h1.filter(Boolean).length === 1 ? p.h1.find(Boolean) : ''))) {
    for (const p of g) add('SEO-072', 'WARNING', p, `shared-h1:${g[0].resource}`, `Same H1 as ${g.length - 1} other URL(s), so it does not name this page: ${p.h1.find(Boolean)}`, 'Make the subject of the page the H1');
  }

  // --- the breadcrumb: the branch of the URL, and one trail for the reader and the engine ---
  const known = new Set([...list.map((u) => sitePath(o, u, u)), ...read.map((p) => p.crumb_parent)]);
  // The folder WordPress is installed in and a language (`/site/`, `/en/`, `/site/en/`) are homes, not
  // branches. The language slug need not be the page's `lang`: Polylang takes any.
  const homes = [o.siteUrl, ...(root ? [new URL('.', root.url)] : [])].map((u) => u.pathname.replace(/\/+$/, ''))
    .filter(Boolean).sort((a, b) => b.length - a.length);
  const segments = (path, lang) => {
    const home = homes.find((h) => path === h || path.startsWith(`${h}/`)) || '';
    const s = path.slice(home.length).split('/').filter(Boolean);
    return s.length && (/^[a-z]{2}(?:-[a-z]{2,4})?$/i.test(s[0]) || s[0].toLowerCase() === lang) ? s.slice(1) : s;
  };
  const parentOf = (p) => { const path = sitePath(o, p.url, p.url); return path.slice(0, path.lastIndexOf('/')); };
  // Branches where the URL and the trail of some page agree. With no first segment in common, a page
  // between two of them is likely in the wrong one (`/beer/item/` under `/port/`); `/blog/post/` under
  // `/news/` is two bases, and no post has `/blog/` as its trail.
  const agreed = new Set(read.filter((p) => p.crumb_parent !== null && p.crumb_parent === parentOf(p)).map((p) => p.crumb_parent));
  for (const p of read) {
    if (p.crumb_parent === null) continue;
    const path = sitePath(o, p.url, p.url);
    const own = parentOf(p);
    const at = segments(path, p.lang);
    const crumb = segments(p.crumb_parent, p.lang);
    const ownParts = segments(own, p.lang);
    // One path inside the other is a shorter or a longer trail of one branch, not another branch.
    // A schema trail that only names the home says less than the page, not something else.
    const sameBranch = (a, b) => a.length > 0 && b.length > 0 && a.slice(0, b.length).every((s, i) => s === b[i]);
    if (crumb[0] === at[0] && ownParts.length && !sameBranch(crumb, ownParts) && known.has(own)) {
      add('SEO-073', 'WARNING', p, 'breadcrumb-off-url', `The URL is under ${own}/ and the breadcrumb says ${p.crumb_parent}/`, 'Take the crumb from the function that builds the permalink', 'code');
    } else if (crumb.length && ownParts.length && crumb[0] !== at[0] && agreed.has(own) && agreed.has(p.crumb_parent)) {
      add('SEO-073', 'INFO', p, 'breadcrumb-other-base', `The URL is under ${own}/ and the breadcrumb says ${p.crumb_parent}/; other pages have each of them in both`, 'Check which branch the page belongs to; if it is the URL, take the crumb from the function that builds the permalink', 'code');
    }
    if (p.schema_parents.length && !p.schema_parents.some((s) => !segments(s, p.lang).length || s === p.crumb_parent || sameBranch(crumb, segments(s, p.lang)))) {
      add('SEO-073', 'INFO', p, 'breadcrumb-off-schema', `The breadcrumb on screen goes up to ${p.crumb_parent || ''}/ and the BreadcrumbList to ${p.schema_parents.map((s) => `${s}/`).join(', ')}`, 'Give the schema the trail the page shows', 'code');
    }
  }

  const measurements = [];
  const findings = [];
  for (const [check, rows] of found) {
    // One row per URL and check: a page repeating both a title and a description is one finding.
    const byResource = new Map();
    for (const row of rows) {
      const held = byResource.get(row.resource);
      if (held) held.message += `; ${row.message}`;
      else byResource.set(row.resource, row);
    }
    const count = { failing: byResource.size, total, population: o.population };
    measurements.push({ check, population: o.population, total, measured: read.length, failing: byResource.size, missed: missed.map((m) => m.resource) });
    findings.push(...[...byResource.values()].map((row) => ({ ...row, count })));
  }
  const summary = { site: o.siteUrl.origin, population: o.population, total, measured: read.length, missed, concurrency: o.concurrency,
    failing: Object.fromEntries(measurements.map((m) => [m.check, m.failing])) };
  if (blocked) summary.stopped = blocked;
  process.stdout.write(JSON.stringify({ summary, measurements, checks_executed: [...found.keys()], findings, pages: read }, null, 2) + '\n');
  if (blocked) process.exitCode = 4;
  else if (findings.length) process.exitCode = 1;
}

main().catch((e) => { process.stderr.write(`head-sweep: ${e.stack || e}\n`); process.exit(3); });
