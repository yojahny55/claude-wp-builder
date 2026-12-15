#!/usr/bin/env node
/**
 * css-leak-check.mjs: a class rule in one page's stylesheet that reaches another page.
 *
 * A multi-page demo ships one stylesheet per page, so `.crumbs`, `.intro`, `.cert`, `.play`
 * or `.det` may mean something different on each. In the theme those files become component
 * sources compiled into ONE bundle, and every rule without a page scope applies to every page.
 * On a real build this was about ten separate parity bugs (collapsed logos, a play button 43px
 * off, wrong phone padding), each found by hand over days, because the "grep for collisions"
 * step was prose and a grep cannot tell a scoped rule from a bare one.
 *
 * Reads every .css source under the given directories (not dist/, *.min.css, node_modules or
 * dot-directories) with the nested-CSS reader in lib/css-rules.mjs: @layer and @media are read
 * as context, `&` nesting is resolved, `@apply` is one opaque declaration (its tokens as a set).
 * A rule's SUBJECT is its last compound selector; only a subject that is one class, with its
 * pseudo-classes and optional pseudo-element, is compared. A rule is SCOPED when something
 * before the subject carries a class (`.page-x .cert`, `body.page-x .cert`, `.wrap .cert`);
 * `body .cert` and a bare `.cert` are not.
 *
 *   collision   the same subject, in the same at-rule context, defined in two files with a
 *               different value for the same property, where at least one rule is unscoped.
 *               Two scoped rules are never compared (they apply under different parents), a
 *               value written the same way is not a difference, and an unscoped rule in a
 *               shared base file (shared, common, base, buttons, ...; --base adds more) against
 *               a scoped override in another file is the base layer doing its job.
 *   modifier    in ONE file, a scoped base rule (`.page-x .cert`) and an unscoped modifier or
 *               state of it (`.cert--2`, `.cert.is-open`, `.cert:hover`) set the same property
 *               to different values and the base now has the higher specificity, or ties and
 *               comes later: scoping the base alone silently beats its own modifiers. Scope
 *               the modifier with the base.
 *
 * Never reported: @font-face and @keyframes, rules under different parents, identical values,
 * shorthand against longhand (the property names are compared as written), and a class that
 * only one file defines (a leak onto a page that styles it elsewhere is for the browser pass).
 *
 * usage:
 *   css-leak-check.mjs <dir>... [--base <file-name-or-path-part>]... [--exclude <path-part>]... [--strict] [--json]
 *
 * exit 0 = no findings, 1 = findings (one FAIL line each), 2 = could not measure (no CSS source
 * under the directories), 3 = crash, 64 = usage.
 */
import './lib/stdio-blocking.mjs';
import { readFileSync, readdirSync, existsSync, statSync } from 'node:fs';
import { join, relative } from 'node:path';
import { parseCss, readDecls, splitList } from './lib/css-rules.mjs';

const USAGE = 'usage: css-leak-check.mjs <dir>... [--base <file-name-or-path-part>]... [--exclude <path-part>]... [--strict] [--json]';
const usage = (msg) => {
  process.stderr.write(`css-leak-check: ${msg}\n${USAGE}\n`);
  process.exit(64);
};

const SKIP_DIRS = new Set(['node_modules', 'vendor', 'dist', 'build']);
// Files that are the shared base layer by name. A project's own names go in with --base.
const BASE_NAME = /^(shared|common|base|global|reset|fonts?|tokens|buttons?|layout|typography|forms?|header|footer|utilities|components)$/i;
const BASE_DIR = /(^|\/)(base|utilities)\//;

function parseArgs(argv) {
  const o = { dirs: [], base: [], exclude: [], json: false, strict: false };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--json') o.json = true;
    else if (a === '--strict') o.strict = true;
    else if (a === '--base' || a.startsWith('--base=')) {
      const v = a === '--base' ? argv[++i] : a.slice('--base='.length);
      if (!v || v.startsWith('--')) usage('--base needs a value');
      o.base.push(v);
    } else if (a === '--exclude' || a.startsWith('--exclude=')) {
      const v = a === '--exclude' ? argv[++i] : a.slice('--exclude='.length);
      if (!v || v.startsWith('--')) usage('--exclude needs a value');
      o.exclude.push(v);
    } else if (a === '--help' || a === '-h') {
      process.stdout.write(`${USAGE}\n`);
      process.exit(0);
    } else if (a.startsWith('--')) usage(`unknown option: ${a}`);
    else o.dirs.push(a);
  }
  if (!o.dirs.length) usage('missing directory');
  for (const d of o.dirs) if (!existsSync(d) || !statSync(d).isDirectory()) usage(`not a directory: ${d}`);
  return o;
}

function walk(dir, out = []) {
  for (const e of readdirSync(dir, { withFileTypes: true })) {
    if (e.name.startsWith('.')) continue;
    const p = join(dir, e.name);
    if (e.isDirectory()) {
      if (!SKIP_DIRS.has(e.name)) walk(p, out);
    } else if (e.name.endsWith('.css') && !e.name.endsWith('.min.css')) out.push(p);
  }
  return out;
}

// What the modifier check calls a page scope: the body or html, or a body-class family. A
// component ancestor (`.card:hover .card__dot`) restyles on purpose and is not one.
const PAGE_SCOPE = /(^|[\s(,])(body|html|:root)\b|\.(page|pg|template|single|archive|tax|home)([-_][\w-]*)?\b/;

// ── selectors ────────────────────────────────────────────────────────────────
/** Compounds of a complex selector, split on top-level whitespace and combinators. */
function compounds(sel) {
  const out = [];
  let depth = 0;
  let cur = '';
  const flush = () => {
    if (cur) out.push(cur);
    cur = '';
  };
  for (const ch of sel.trim()) {
    if (ch === '(' || ch === '[') depth++;
    else if (ch === ')' || ch === ']') depth = Math.max(0, depth - 1);
    if (depth === 0 && /[\s>+~]/.test(ch)) flush();
    else cur += ch;
  }
  flush();
  return out;
}

/** Strips (...) and [...] groups, to read what a compound has at its own top level. */
const topLevel = (c) => {
  let out = '';
  let depth = 0;
  for (const ch of c) {
    if (ch === '(' || ch === '[') depth++;
    if (depth === 0) out += ch;
    if (ch === ')' || ch === ']') depth = Math.max(0, depth - 1);
  }
  return out;
};

/** Specificity of one compound as [ids, classes+attributes+pseudo-classes, types]. :where() is 0. */
function specificity(sel) {
  let a = 0;
  let b = 0;
  let c = 0;
  for (const comp of compounds(sel)) {
    const bare = comp.replace(/:where\((?:[^()]|\([^()]*\))*\)/g, '');
    const top = topLevel(bare);
    a += (top.match(/#[\w-]+/g) || []).length;
    b += (top.match(/(?<!:)\.[\w-]+/g) || []).length + (bare.match(/\[[^\]]*\]/g) || []).length;
    b += (top.match(/(?<!:):(?!:)[\w-]+/g) || []).filter((p) => !/^:(is|not|has)$/.test(p)).length;
    for (const m of bare.matchAll(/:(?:is|not|has)\(((?:[^()]|\([^()]*\))*)\)/g)) b += (m[1].match(/\.[\w-]+/g) || []).length ? 1 : 0;
    c += (top.match(/::[\w-]+|:(?:before|after|first-line|first-letter)\b/g) || []).length;
    const tag = top.match(/^[a-zA-Z][\w-]*/);
    if (tag) c++;
  }
  return [a, b, c];
}
const cmpSpec = (x, y) => x[0] - y[0] || x[1] - y[1] || x[2] - y[2];

/**
 * One class rule read for the check, or null: the last compound must be a single class (plus
 * pseudo-classes, plus at most one pseudo-element), with no tag, id or attribute.
 */
function readSubject(selector) {
  const comps = compounds(selector);
  if (!comps.length) return null;
  const last = comps[comps.length - 1];
  const ancestors = comps.slice(0, -1).join(' ');
  const top = topLevel(last);
  const pe = (top.match(/::[\w-]+|:(?:before|after|first-line|first-letter)\b/) || [''])[0].replace(/^:(?!:)/, '::');
  const classes = top.match(/(?<!:)\.[\w-]+/g) || [];
  const rest = top.replace(/::?(?:before|after|first-line|first-letter)\b|::[\w-]+/g, '');
  const states = (last.match(/(?<!:):(?!:)[\w-]+(?:\((?:[^()]|\([^()]*\))*\))?/g) || []).filter((s) => !/^:(before|after|first-line|first-letter)\b/.test(s));
  const hasOther = /#|\[|^[a-zA-Z*]/.test(rest) || /(?<!:)#/.test(last.replace(/\((?:[^()]|\([^()]*\))*\)/g, ''));
  return {
    classes: classes.map((c) => c.slice(1)),
    states: states.sort().join(''),
    pe,
    simple: classes.length === 1 && !hasOther,
    ancestors,
    page: PAGE_SCOPE.test(ancestors),
    scoped: /\.[a-zA-Z_][\w-]*/.test(ancestors.replace(/:not\((?:[^()]|\([^()]*\))*\)/g, '')),
    spec: specificity(selector),
  };
}

// ── declarations ─────────────────────────────────────────────────────────────
// `fluid` is true when the root font-size is not the browser's 16px: then 1rem is not 16px and
// rem and px are different units. Decimals are still normalised, to four places, so a
// converter's `1.17188rem` equals `1.171875rem`.
const normValue = (v, fluid) => {
  let x = v
    .toLowerCase()
    .replace(/\s+/g, ' ')
    .replace(/\s*,\s*/g, ',')
    .replace(/\(\s+/g, '(')
    .replace(/\s+\)/g, ')');
  x = fluid
    ? x.replace(/(?<![\w.])(-?\d*\.?\d+)rem\b/g, (_, n) => `${Math.round(parseFloat(n) * 1e4) / 1e4}rem`)
    : x.replace(/(?<![\w.])(-?\d*\.?\d+)rem\b/g, (_, n) => `${Math.round(parseFloat(n) * 1600) / 100}px`);
  return x
    .replace(/(?<![\w.])(-?)0+(?=\.\d)/g, '$1')
    .replace(/(?<![\w.-])(-?)0(?:px|rem|em|%)(?![\w-])/g, '0')
    .trim();
};

/** An at-rule prelude as one string: spacing normalised, rem and em at 16px (media queries ignore the root font-size). */
const normCtx = (c) =>
  c
    .toLowerCase()
    .replace(/\s+/g, ' ')
    .replace(/\s*:\s*/g, ':')
    .replace(/\(\s+/g, '(')
    .replace(/\s+\)/g, ')')
    .replace(/(?<![\w.])(-?\d*\.?\d+)(?:rem|em)\b/g, (_, n) => `${Math.round(parseFloat(n) * 1600) / 100}px`)
    .replace(/(?<![\w.])(-?)0+(?=\.\d)/g, '$1');

/** property -> value for one rule body, with ` !important` kept; `@apply` is the sorted token set, as one opaque value. */
function declsOf(body, fluid) {
  const { decl, apply, important } = readDecls(body);
  const out = {};
  for (const [k, v] of Object.entries(decl)) out[k] = normValue(v, fluid) + (important.has(k) ? ' !important' : '');
  if (apply.length) out['@apply'] = [...new Set(apply)].sort().join(' ');
  return out;
}

/** True unless every font-size on html or :root is absent, 100%, 16px or 1rem (a custom property is resolved). */
function rootIsFluid(files) {
  const vars = {};
  const sizes = [];
  for (const file of files)
    for (const r of parseCss(readFileSync(file.path, 'utf8'))) {
      if (!splitList(r.selector).some((x) => /^(html|:root)(?![\w-])/i.test(x.trim()) && !/[\s>+~]/.test(x.trim().replace(/\([^)]*\)/g, '')))) continue;
      const { decl } = readDecls(r.body);
      for (const [k, v] of Object.entries(decl)) {
        if (k.startsWith('--')) vars[k] = v.trim();
        else if (k === 'font-size') sizes.push(v.trim());
      }
    }
  const plain = (v, depth = 0) => {
    const m = v.match(/^var\(\s*(--[\w-]+)\s*(?:,\s*([^)]*))?\)$/);
    if (m) return depth < 5 && (m[1] in vars ? plain(vars[m[1]], depth + 1) : m[2] !== undefined && plain(m[2].trim(), depth + 1));
    return /^(100%|16px|1rem|1em|medium)$/i.test(v);
  };
  return !sizes.every((v) => plain(v));
}

// ── collect ──────────────────────────────────────────────────────────────────
const SKIP_AT = /^@(font-face|keyframes|-webkit-keyframes|property|counter-style|page)\b/i;
const ctxKey = (ctx) => ctx.filter((c) => !/^@layer\b/i.test(c)).map(normCtx).join(' | ');

function collect(files, fluid) {
  const entries = [];
  for (const file of files) {
    const text = readFileSync(file.path, 'utf8');
    for (const r of parseCss(text)) {
      if (r.ctx.some((c) => SKIP_AT.test(c))) continue;
      const decls = declsOf(r.body, fluid);
      if (!Object.keys(decls).length) continue;
      const line = text.slice(0, r.start).split('\n').length;
      for (const sel of splitList(r.selector)) {
        const s = readSubject(sel);
        if (!s || !s.classes.length) continue;
        entries.push({ file, line, selector: sel, ctx: ctxKey(r.ctx), decls, ...s });
      }
    }
  }
  return entries;
}
// ── checks ───────────────────────────────────────────────────────────────────
function findCollisions(entries, isBase) {
  const groups = new Map();
  for (const e of entries) {
    if (!e.simple) continue;
    const key = `${e.ctx}\0.${e.classes[0]}${e.states}${e.pe}`;
    if (!groups.has(key)) groups.set(key, []);
    groups.get(key).push(e);
  }
  const found = [];
  for (const [key, list] of groups) {
    const byFile = new Map();
    for (const e of list) {
      if (!byFile.has(e.file.path)) byFile.set(e.file.path, []);
      byFile.get(e.file.path).push(e);
    }
    if (byFile.size < 2) continue;
    const files = [...byFile.keys()].sort();
    const scopedIn = new Set(list.filter((e) => e.scoped).map((e) => e.file.path));
    for (let i = 0; i < files.length; i++)
      for (let j = i + 1; j < files.length; j++)
        for (const a of byFile.get(files[i]))
          for (const b of byFile.get(files[j])) {
            if (a.scoped && b.scoped) continue;
            // The unscoped side in a shared base file, against a scoped override elsewhere.
            const mixed = a.scoped !== b.scoped;
            if (mixed) {
              const bare = a.scoped ? b : a;
              if (isBase(bare.file)) continue;
              // Overridden under a scope by two or more other files: the rule is the shared
              // component those pages reuse, not one page's styling.
              if ([...scopedIn].filter((p) => p !== bare.file.path).length >= 2) continue;
            }
            for (const prop of Object.keys(a.decls)) {
              if (!(prop in b.decls) || a.decls[prop] === b.decls[prop]) continue;
              found.push({ kind: 'collision', mixed, key: key.split('\0')[1], ctx: key.split('\0')[0], prop, a, b });
            }
          }
  }
  return found;
}

function findModifiers(entries) {
  const found = [];
  const byFile = new Map();
  for (const e of entries) {
    if (!byFile.has(e.file.path)) byFile.set(e.file.path, []);
    byFile.get(e.file.path).push(e);
  }
  for (const list of byFile.values()) {
    const bases = list.filter((e) => e.simple && e.page && !e.states);
    for (const base of bases) {
      const cls = base.classes[0];
      for (const m of list) {
        if (m === base || m.scoped || m.ctx !== base.ctx || m.pe !== base.pe) continue;
        // A modifier or a state of the same class: `.cert--2`, `.cert.is-open`, `.cert:hover`.
        const bem = m.classes.some((c) => c.startsWith(`${cls}--`));
        const compound = m.classes.includes(cls) && (m.classes.length > 1 || m.states);
        if (!bem && !compound) continue;
        // The modifier and the base must style the same element: the base's own ancestors do
        // not matter here, only that the modifier lost the scope the base gained.
        const c = cmpSpec(base.spec, m.spec);
        if (c < 0 || (c === 0 && base.line < m.line)) continue;
        for (const prop of Object.keys(m.decls)) {
          if (!(prop in base.decls) || base.decls[prop] === m.decls[prop]) continue;
          // An !important modifier wins whatever the base's specificity is, unless the base's
          // declaration is !important too: then specificity decides again.
          if (m.decls[prop].endsWith(' !important') && !base.decls[prop].endsWith(' !important')) continue;
          found.push({ kind: 'modifier', key: m.selector, ctx: m.ctx, prop, a: base, b: m });
        }
      }
    }
  }
  return found;
}

// ── main ─────────────────────────────────────────────────────────────────────
function main() {
  const o = parseArgs(process.argv.slice(2));
  const files = [...new Set(o.dirs.flatMap((d) => walk(d).map((p) => ({ path: p, base: d }))).map((x) => x.path))]
    .sort()
    .map((p) => ({ path: p, base: o.dirs.find((d) => p.startsWith(d)) || o.dirs[0] }))
    .filter((f) => !o.exclude.some((x) => relative(f.base, f.path).includes(x)));
  if (!files.length) {
    process.stderr.write('css-leak-check: no .css source under the given directories\n');
    process.exit(2);
  }
  for (const f of files) f.rel = relative(f.base, f.path) || f.path;
  const isBase = (f) => {
    const name = f.rel.replace(/^.*\//, '').replace(/\.css$/, '');
    return BASE_NAME.test(name) || BASE_DIR.test(f.rel) || o.base.some((b) => f.rel.includes(b));
  };

  const fluid = rootIsFluid(files);
  const entries = collect(files, fluid);
  const seen = new Set();
  const findings = [...findCollisions(entries, isBase), ...findModifiers(entries)].filter((f) => {
    const k = [f.kind, f.key, f.ctx, f.prop, f.a.file.rel, f.a.line, f.b.file.rel, f.b.line].join('\0');
    if (seen.has(k)) return false;
    seen.add(k);
    return true;
  });

  // One line per pair of rules, with every property that differs: a page file repeats the
  // same collision in each of its declarations, and thirty lines hide the second selector.
  const grouped = new Map();
  for (const f of findings) {
    const k = [f.kind, f.key, f.ctx, f.a.file.rel, f.a.line, f.b.file.rel, f.b.line].join('\0');
    if (!grouped.has(k)) grouped.set(k, { ...f, props: [] });
    grouped.get(k).props.push(f.prop);
  }
  const lines = [...grouped.values()].map((g) => ({ ...g, level: g.mixed && !o.strict ? 'WARN' : 'FAIL' }));
  const scopeOf = (e) => (e.scoped ? `scoped: ${e.ancestors}` : 'unscoped');
  const where = (e) => `${e.file.rel}:${e.line}`;
  const diff = (g) => g.props.map((p) => `${p} ${g.a.decls[p]} != ${g.b.decls[p]}`).join('; ');
  const fails = lines.filter((g) => g.level === 'FAIL').length;
  if (o.json) {
    process.stdout.write(
      JSON.stringify(
        {
          files: files.length,
          fluid_root: fluid,
          findings: lines.map((g) => ({
            level: g.level,
            kind: g.kind,
            selector: g.key,
            context: g.ctx || null,
            properties: g.props.map((p) => ({ property: p, a: g.a.decls[p], b: g.b.decls[p] })),
            a: { at: where(g.a), selector: g.a.selector, scope: scopeOf(g.a) },
            b: { at: where(g.b), selector: g.b.selector, scope: scopeOf(g.b) },
          })),
        },
        null,
        2
      ) + '\n'
    );
  } else {
    for (const g of lines) {
      const ctx = g.ctx ? ` in ${g.ctx}` : '';
      if (g.kind === 'collision')
        console.log(
          `${g.level}: ${where(g.a)} vs ${where(g.b)} [collision] ${g.key}${ctx}: ${diff(g)} (${scopeOf(g.a)}; ${scopeOf(g.b)}). ${g.mixed ? 'Check that no page without its own rule inherits the unscoped one' : 'Scope each page-specific rule under its page class'}`
        );
      else
        console.log(
          `FAIL: ${where(g.a)} vs ${where(g.b)} [modifier] ${g.a.selector} (${scopeOf(g.a)}) now outranks ${g.b.selector}${ctx}: ${diff(g)}. Scope the modifier under the same page class as its base`
        );
    }
    if (fluid) console.log('NOTE: the root font-size is not 16px (fluid or custom): rem and px are compared as different units');
    const warns = lines.length - fails;
    if (fails) console.log(`FAIL: ${fails} finding(s)${warns ? `, ${warns} warning(s)` : ''}`);
    else console.log(`PASS: css-leak-check (${files.length} file(s))${warns ? `, ${warns} warning(s)` : ''}`);
  }
  process.exit(fails ? 1 : 0);
}

try {
  main();
} catch (err) {
  process.stderr.write(`css-leak-check: ${err && err.stack ? err.stack : err}\n`);
  process.exit(3);
}
