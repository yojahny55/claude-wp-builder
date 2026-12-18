#!/usr/bin/env node
/**
 * detect-selectors.mjs: fit the browser suite's audit.config.js to the site it audits.
 *
 * The template's selectors are an example (the logo link points at example.com), and a suite
 * that runs with them reports a false "no link to home" on every page of every site. This reads
 * the home page once (one GET, made by bin/audit-suite.sh after the production gate) and writes
 * the two selectors that cannot be guessed into the config:
 *
 *   logoLink        the link to the home page inside the header: `a[rel~="home"]` when the
 *                   markup carries it, otherwise the header link whose href is the home URL.
 *   actionElements  the button classes the site really uses (WooCommerce `.button`, a theme's
 *                   `.btn-*`) on `<a>`, `<button>` and `<input>` in the header and main, plus
 *                   plain buttons.
 *
 * Only a key still at the template's value (or naming example.com) is rewritten: a selector
 * somebody fitted by hand is never touched, and a re-run on a fitted config sends no request.
 * What cannot be detected stays a placeholder and the run is refused rather than measuring
 * with it.
 *
 * Usage: detect-selectors.mjs --config <audit.config.js> --template <template audit.config.js>
 *                             --url <base-url> [--html <file>]   (--html: read a fixture, no request)
 *
 * Exit codes:
 *   0  nothing needed fitting, or every placeholder was replaced (the config was edited)
 *   1  a placeholder is still there after detection (stderr names the keys)
 *   2  the home page could not be fetched, so the placeholders are still there
 *   64 usage
 */
import { readFileSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { resolve } from 'node:path';

const KEYS = ['logoLink', 'actionElements'];
const BUTTON_CLASS = /(?:^|[-_])(?:btn|button)(?:[-_]|$)/i;

export function isPlaceholder(value, templateValue) {
  if (typeof value !== 'string' || !value.trim()) return true;
  if (/example\.com/i.test(value)) return true;
  return value === templateValue;
}

// ---- a small tag tokenizer: enough for a head/header/main walk, no dependency -------------
const attrsOf = (raw) => {
  const out = {};
  for (const m of raw.matchAll(/([^\s"'<>/=]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+)))?/g)) {
    out[m[1].toLowerCase()] = m[2] ?? m[3] ?? m[4] ?? '';
  }
  return out;
};

export function tokenize(html) {
  const clean = html
    .replace(/<!--[\s\S]*?-->/g, '')
    .replace(/<(script|style|template|noscript)\b[\s\S]*?<\/\1\s*>/gi, '');
  const tokens = [];
  for (const m of clean.matchAll(/<(\/?)([a-zA-Z][a-zA-Z0-9-]*)((?:"[^"]*"|'[^']*'|[^>"'])*)>/g)) {
    tokens.push({ close: m[1] === '/', name: m[2].toLowerCase(), attrs: m[1] ? {} : attrsOf(m[3]) });
  }
  return tokens;
}

/** The tokens between the first <name> and its matching </name>, or null. */
function region(tokens, name) {
  const start = tokens.findIndex((t) => !t.close && t.name === name);
  if (start < 0) return null;
  let depth = 0;
  for (let i = start; i < tokens.length; i += 1) {
    if (tokens[i].name !== name) continue;
    depth += tokens[i].close ? -1 : 1;
    if (depth === 0) return tokens.slice(start + 1, i);
  }
  return tokens.slice(start + 1);
}

const classesOf = (t) => String(t.attrs.class || '').split(/\s+/).filter(Boolean);
const cssIdent = (c) => /^-?[A-Za-z_][\w-]*$/.test(c) ? c : null;

function isHome(href, base) {
  try {
    const u = new URL(href, base);
    const b = new URL(base);
    const strip = (h) => h.toLowerCase().replace(/^www\./, '');
    if (strip(u.hostname) !== strip(b.hostname)) return false;
    return u.pathname === '/' || u.pathname === b.pathname;
  } catch { return false; }
}

/** { logoLink, actionElements } -- a key is absent when the page gave no evidence for it. */
export function detect(html, baseUrl) {
  const tokens = tokenize(html);
  const header = region(tokens, 'header');
  const main = region(tokens, 'main');
  const prefix = header ? 'header ' : '';
  const found = {};

  const anchors = (header || tokens).filter((t) => !t.close && t.name === 'a' && t.attrs.href !== undefined);
  const byRel = anchors.find((t) => /(?:^|\s)home(?:\s|$)/i.test(t.attrs.rel || ''));
  if (byRel) {
    found.logoLink = `${prefix}a[rel${(byRel.attrs.rel || '').trim().toLowerCase() === 'home' ? '' : '~'}="home"]`;
  } else {
    const home = anchors.find((t) => isHome(t.attrs.href, baseUrl));
    if (home) {
      const cls = classesOf(home).map(cssIdent).find(Boolean);
      found.logoLink = cls ? `${prefix}a.${cls}` : `${prefix}a[href="${home.attrs.href.replace(/"/g, '\\"')}"]`;
    }
  }

  const scope = [...(header || []), ...(main || [])];
  const pool = (header || main) ? scope : tokens;
  const counts = new Map();
  for (const t of pool) {
    if (t.close || !['a', 'button', 'input'].includes(t.name)) continue;
    if (t.name === 'input' && !/^(submit|button)$/i.test(t.attrs.type || '')) continue;
    for (const c of classesOf(t)) if (cssIdent(c) && BUTTON_CLASS.test(c)) counts.set(c, (counts.get(c) || 0) + 1);
  }
  const top = [...counts].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0])).slice(0, 5).map(([c]) => `.${c}`);
  found.actionElements = [...top, 'button', '[role="button"]'].join(', ');
  found.buttonClasses = top;
  return found;
}

// Single quotes like the template when the value allows it, so the file stays readable.
const quoteJs = (s) => (/['\\\n]/.test(s) ? JSON.stringify(s) : `'${s}'`);

/** Rewrite `key: '<string>'` in the config source; null when the key has no string literal. */
export function setKey(source, key, value) {
  const re = new RegExp(`(\\b${key}:\\s*)(?:'(?:[^'\\\\]|\\\\.)*'|"(?:[^"\\\\]|\\\\.)*")`);
  return re.test(source) ? source.replace(re, (_, lead) => `${lead}${quoteJs(value)}`) : null;
}

async function main() {
  const args = process.argv.slice(2);
  const opt = (name) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : undefined; };
  const config = opt('--config');
  const template = opt('--template');
  const url = opt('--url');
  const htmlFile = opt('--html');
  if (!config || !template || !url) {
    console.error('usage: detect-selectors.mjs --config <audit.config.js> --template <audit.config.js> --url <base-url> [--html <file>]');
    process.exit(64);
  }
  const req = createRequire(import.meta.url);
  const load = (p) => {
    const saved = process.env.BASE_URL;
    delete process.env.BASE_URL;
    try { return req(resolve(p)); } finally { if (saved !== undefined) process.env.BASE_URL = saved; }
  };
  const have = (load(config).selectors) || {};
  const tpl = (load(template).selectors) || {};
  const open = KEYS.filter((k) => isPlaceholder(have[k], tpl[k]));
  if (!open.length) process.exit(0);

  let html;
  let base = url;
  try {
    if (htmlFile) html = readFileSync(htmlFile, 'utf8');
    else {
      // Redirects are followed by hand and only inside the audited host: the production gate
      // covers that host alone, so a clone redirecting to production is not read (and its
      // selectors are never written into this config).
      const bare = (h) => h.toLowerCase().replace(/^www\./, '');
      const origin = bare(new URL(url).host);
      let hop = url;
      let res;
      for (let n = 0; ; n += 1) {
        res = await fetch(hop, { redirect: 'manual', signal: AbortSignal.timeout(30000), headers: { 'user-agent': 'audit-suite-selector-detection' } });
        if (res.status < 300 || res.status >= 400 || !res.headers.get('location')) break;
        const next = new URL(res.headers.get('location'), hop);
        if (bare(next.host) !== origin) throw new Error(`redirects to another host (${next.host}); not followed`);
        if (n >= 5) throw new Error('too many redirects');
        hop = next.href;
      }
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      base = hop;
      html = await res.text();
    }
  } catch (e) {
    const why = (e && e.cause && e.cause.code) || (e && e.message) || String(e);
    console.error(`audit-suite: could not read ${url} to detect the selectors (${why}); still placeholders in ${config}: ${open.join(', ')}`);
    process.exit(2);
  }

  const found = detect(html, base);
  let source = readFileSync(config, 'utf8');
  const missing = [];
  for (const k of open) {
    if (!found[k]) { missing.push(k); continue; }
    const next = setKey(source, k, found[k]);
    if (next === null) { missing.push(k); continue; }
    source = next;
    console.log(`audit-suite: detected ${k}: ${found[k]}`);
  }
  if (open.length > missing.length) writeFileSync(config, source);
  if (missing.length) {
    console.error(`audit-suite: could not detect ${missing.join(', ')} from ${base}; still placeholders in ${config}`);
    process.exit(1);
  }
  process.exit(0);
}

import { fileURLToPath } from 'node:url';
if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) await main();
