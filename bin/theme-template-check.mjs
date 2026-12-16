#!/usr/bin/env node
/**
 * theme-template-check.mjs: static checks over a theme's PHP that no build step fails on.
 *
 * Each rule below is a defect that shipped on a real build because nothing refused it:
 *
 *   abspath  Every theme PHP file carries the quoted `defined( 'ABSPATH' )` guard. The
 *            agents already required it, including in inc/seed/*.php, and sixteen seed
 *            files shipped without it anyway. A contract nobody runs is not a gate.
 *            The unquoted `defined( ABSPATH )` form is a PHP 8 fatal and fails too.
 *
 *   classes  (Tailwind themes with a compiled assets/css/dist/*.css) Every class token
 *            that looks like a Tailwind utility must exist as a selector in the compiled
 *            CSS. A template carried `group-aria-[expanded=&quot;false&quot;]:rotate-90`:
 *            an HTML entity inside an arbitrary variant, which Tailwind cannot match, so
 *            it emitted nothing and the icon never rotated. Nobody noticed, because a
 *            missing utility is silent. Two failures:
 *              - an HTML entity (`&quot;`, `&#39;`) inside a class token, always;
 *              - a utility-shaped token (a `variant:`, an `[arbitrary]` value, or a known
 *                utility prefix with a Tailwind-shaped value) absent from dist/*.css.
 *            BEM and component classes (`card__title`, `btn--primary`), `js-*` hooks and
 *            plain words are not utility-shaped and are ignored. A token built at runtime
 *            (`card--<?php echo $x; ?>`, `' . $class . '`) cannot be checked statically:
 *            it is listed as CANNOT VERIFY and never fails the run. The theme's own tests/ are
 *            not rendered and are skipped, and so is a regular expression that looks for
 *            `class="…"` (`preg_match( '#class="[^"]*crumbs#' )`): it is not markup.
 *
 *   widgets  Markup that needs a script ships with it: `role="tab"` needs the tabs
 *            module, an accordion trigger (`data-accordion-trigger`) the accordion one,
 *            and a `data-directory` filter bar the directory-filter one, each imported
 *            from assets/js/src/index.js. A build's tabs once moved only the underline
 *            marker and never switched a panel.
 *
 *   arbitrary  A Tailwind arbitrary value or property with PHP inside the brackets
 *            (`[--w:<?php echo $w; ?>]`, `w-[<?php … ?>px]`). The scanner reads the source,
 *            so the class is never generated, and a script reading `el.style` never sees it.
 *            Fails; the value goes in `style="--w:…"`. A token with PHP outside brackets
 *            (`card--<?php … ?>`) stays CANNOT VERIFY under `classes`.
 *
 *   globals  A main template (theme-root index, home, front-page, page*, single*, archive*,
 *            taxonomy*, category*, tag*, author*, date, search, 404, and page-templates/*.php)
 *            is included at global scope, so a top-level `$pages = …` writes a WordPress
 *            global that `the_post()` / `setup_postdata()` overwrite on the first iteration.
 *            An archive pager counted from `$pages` never ended. Only the globals core
 *            overwrites in the loop are checked (`$id $authordata $currentday $currentmonth
 *            $page $pages $multipage $numpages $post`), plus `$posts` and `$wp_query`, which
 *            alias the main query. header, footer, sidebar and comments templates are loaded
 *            by load_template(), a function: there only the names it declares global (`$id
 *            $post $posts $wp_query`) are checked. `$more` is never checked: `$more = 0`
 *            before a loop is a documented idiom. Code inside a function, closure or
 *            arrow function is local; `foreach ( … as $post )` and `global $post;` are not
 *            assignments; `$post` is left alone in a file that calls `setup_postdata()`.
 *
 *   sprintf  `sprintf()` / `printf()` / `vsprintf()` / `vprintf()` whose FORMAT is read
 *            straight from an editable field (`get_field`, `get_sub_field`, `get_option`,
 *            `get_theme_mod`, `get_post_meta`, with or without a prefix and casts). An editor
 *            who types "100%" makes it throw a ValueError on PHP 8 and takes the page down.
 *            Fill the known placeholders with `str_replace` / `strtr`.
 *
 *   wpdate   `wp_date( $fmt, strtotime( $x ) )` where `$x` carries no zone. WordPress sets
 *            PHP to UTC, so a date-only value is midnight UTC and prints the previous day in
 *            any zone west of it. Fine when the `strtotime()` argument holds a literal with
 *            a zone (`$x . ' 12:00:00 UTC'`, `+00:00`, `GMT`, `America/Havana`), a time literal
 *            followed by more (`' 12:00 ' . $tz`), or a `*_gmt` source. `date_i18n()` is not affected.
 *
 * usage:
 *   theme-template-check.mjs <theme-dir> [--rule abspath|classes|widgets|arbitrary|globals|sprintf|wpdate]... [--entry <js-file>]
 *
 * `widgets` reads the script entry named by `--entry` (relative to the theme), else the file
 * a package.json script passes to `wp-scripts build|start`, else assets/js/src/index.js; the
 * modules must sit next to that entry. A finding names the entry file it read.
 *
 * exit 0 = PASS (CANNOT VERIFY and SKIP lines are information), 1 = FAIL, 2 = usage.
 */
import './lib/stdio-blocking.mjs';
import { readFileSync, readdirSync, existsSync, statSync } from 'node:fs';
import { join, relative, dirname } from 'node:path';

const USAGE = 'usage: theme-template-check.mjs <theme-dir> [--rule abspath|classes|widgets|arbitrary|globals|sprintf|wpdate]... [--entry <js-file>]';
const usage = (why) => {
  console.error(`${why}\n${USAGE}`);
  process.exit(2);
};
const ALL = ['abspath', 'classes', 'widgets', 'arbitrary', 'globals', 'sprintf', 'wpdate'];
const args = process.argv.slice(2);
const picked = [];
let theme;
let entryArg;
for (let i = 0; i < args.length; i++) {
  const a = args[i];
  if (a === '--rule') {
    const r = args[++i];
    if (r === undefined) usage('--rule needs a value');
    if (!ALL.includes(r)) usage(`unknown rule: ${r}`);
    picked.push(r);
  } else if (a === '--entry') {
    entryArg = args[++i];
    if (entryArg === undefined || entryArg.startsWith('--')) usage('--entry needs a value');
  } else if (a.startsWith('--')) {
    usage(`unknown option: ${a}`);
  } else if (theme !== undefined) {
    usage(`more than one theme dir: ${theme}, ${a}`);
  } else {
    theme = a;
  }
}
if (theme === undefined) usage('missing theme dir');
if (!existsSync(theme) || !statSync(theme).isDirectory()) usage(`not a directory: ${theme}`);
const rules = picked.length ? picked : ALL;

const SKIP_DIRS = new Set(['node_modules', 'vendor', '.git', '.codebase-memory']);
function walk(dir, ext, out = []) {
  for (const e of readdirSync(dir, { withFileTypes: true })) {
    if (e.isDirectory()) {
      if (!SKIP_DIRS.has(e.name)) walk(join(dir, e.name), ext, out);
    } else if (e.name.endsWith(ext)) {
      out.push(join(dir, e.name));
    }
  }
  return out;
}

// `*.asset.php` is written by @wordpress/scripts on every build (a bare `return array()`),
// so it is neither a template nor a file anyone can keep a guard in.
const phpFiles = walk(theme, '.php').filter((f) => !f.endsWith('.asset.php')).sort();
const rel = (f) => relative(theme, f);

// Comments are blanked before any rule scans a file: a docblock that mentions
// `defined( ABSPATH )`, or a commented-out `<div class="mt-[999px]">` or
// `<button role="tab">`, is not code. Each comment becomes spaces with its newlines
// kept, so line numbers stay true. Outside PHP only `<!-- -->` is a comment; inside
// a PHP block `//`, `#` (not a `#[` attribute) and `/* */` are, and quoted strings are
// skipped so `'https://…'` or `echo '<div class="…">'` stay intact. A line comment
// ends at the newline or at a `?>`, as PHP ends it.
const blank = (s) => s.replace(/[^\n]/g, ' ');
function stripComments(src) {
  let out = '';
  let i = 0;
  const n = src.length;
  while (i < n) {
    const open = src.slice(i).search(/<\?(?:php\b|=)?|<!--/);
    if (open === -1) {
      out += src.slice(i);
      break;
    }
    out += src.slice(i, i + open);
    i += open;
    if (src.startsWith('<!--', i)) {
      const end = src.indexOf('-->', i + 4);
      const stop = end === -1 ? n : end + 3;
      out += blank(src.slice(i, stop));
      i = stop;
      continue;
    }
    // Inside a PHP block until `?>` outside a string or comment.
    const tag = /^<\?(?:php\b|=)?/.exec(src.slice(i))[0];
    out += tag;
    i += tag.length;
    while (i < n) {
      const c = src[i];
      if (c === '?' && src[i + 1] === '>') {
        out += '?>';
        i += 2;
        break;
      }
      // A heredoc/nowdoc body is a string too: an apostrophe in it opens nothing.
      const doc = c === '<' ? /^<<<[ \t]*(['"]?)([A-Za-z_]\w*)\1\r?\n/.exec(src.slice(i, i + 80)) : null;
      if (doc) {
        const close = new RegExp(`\\n[ \\t]*${doc[2]}\\b`).exec(src.slice(i + doc[0].length - 1));
        const stop = close ? i + doc[0].length - 1 + close.index + close[0].length : n;
        out += src.slice(i, stop);
        i = stop;
        continue;
      }
      if (c === "'" || c === '"') {
        let j = i + 1;
        while (j < n && src[j] !== c) j += src[j] === '\\' ? 2 : 1;
        out += src.slice(i, j + 1);
        i = j + 1;
        continue;
      }
      if (c === '/' && src[i + 1] === '*') {
        const end = src.indexOf('*/', i + 2);
        const stop = end === -1 ? n : end + 2;
        out += blank(src.slice(i, stop));
        i = stop;
        continue;
      }
      if ((c === '/' && src[i + 1] === '/') || (c === '#' && src[i + 1] !== '[')) {
        let j = i;
        while (j < n && src[j] !== '\n' && !(src[j] === '?' && src[j + 1] === '>')) j++;
        out += blank(src.slice(i, j));
        i = j;
        continue;
      }
      out += c;
      i++;
    }
  }
  return out;
}

// Each file is read and stripped once; every rule reads this map.
const sources = new Map(phpFiles.map((f) => [f, stripComments(readFileSync(f, 'utf8'))]));
const lineAt = (text, idx) => text.slice(0, idx).split('\n').length;
let failures = 0;
const fail = (msg) => {
  failures++;
  console.log(`FAIL: ${msg}`);
};

// ── abspath ──────────────────────────────────────────────────────────────────
if (rules.includes('abspath')) {
  const quoted = /defined\s*\(\s*(['"])ABSPATH\1\s*\)/;
  const unquoted = /defined\s*\(\s*ABSPATH\s*\)/;
  for (const f of phpFiles) {
    const src = sources.get(f);
    const m = unquoted.exec(src);
    if (m) {
      fail(`${rel(f)}:${lineAt(src, m.index)}: unquoted defined( ABSPATH ) is a PHP 8 fatal; quote the constant`);
    } else if (!quoted.test(src.split('\n').slice(0, 60).join('\n'))) {
      fail(`${rel(f)}: no defined( 'ABSPATH' ) guard in its first 60 lines`);
    }
  }
}

// ── classes ──────────────────────────────────────────────────────────────────
const DYN = '\u0000';
const ENTITY = /&(?:[a-zA-Z][a-zA-Z0-9]*|#\d+|#x[0-9a-fA-F]+);/;

function unescapeCssIdent(s) {
  return s
    .replace(/\\([0-9a-fA-F]{1,6})[ \t\n]?/g, (_, h) => String.fromCodePoint(parseInt(h, 16)))
    .replace(/\\(.)/g, '$1');
}

// Classes are read from selectors only: the text before each `{`, minus any
// declarations that precede a nested rule (`color: red; &:hover {`). Declaration
// values (`0.5`, `url(a.svg)`) and at-rule preludes (`@media (width >= 40.5rem)`)
// would otherwise add classes that no selector defines.
function compiledClasses(distFiles) {
  const set = new Set();
  const re = /\.((?:[_a-zA-Z0-9\u00a0-\uffff-]|\\[0-9a-fA-F]{1,6}[ \t\n]?|\\[^\n0-9a-fA-F])+)/g;
  for (const f of distFiles) {
    const css = readFileSync(f, 'utf8').replace(/\/\*[\s\S]*?\*\//g, '');
    for (const chunk of css.matchAll(/(?:\\[\s\S]|[^{}\\])*\{/g)) {
      const prelude = chunk[0].slice(0, -1).split(/;(?![^(]*\))/).pop().trim();
      if (!prelude || prelude.startsWith('@')) continue;
      for (const m of prelude.matchAll(re)) set.add(unescapeCssIdent(m[1]));
    }
  }
  return set;
}

// Theme token names (`--color-brand`, `--font-display`) make `bg-brand` / `font-display`
// utility-shaped; without them a project colour could never be checked.
function themeTokens(cssFiles) {
  const names = new Set();
  for (const f of cssFiles) {
    const css = readFileSync(f, 'utf8');
    for (const m of css.matchAll(/--(?:color|font|text|spacing|radius|shadow|breakpoint)-([a-zA-Z0-9-]+)\s*:/g)) {
      names.add(m[1]);
    }
  }
  return names;
}

// Same families as bin/tailwind-native-check.sh rule 6, widened to the prefixes a
// converted template actually carries.
const BARE = new Set(('flex grid block hidden contents sticky absolute relative fixed static truncate italic ' +
  'underline uppercase lowercase capitalize container inline inline-block inline-flex inline-grid sr-only ' +
  'not-sr-only visible invisible rounded border shadow grow shrink transition prose antialiased isolate ' +
  'table inline-table resize').split(' '));
const PFX = ('px py pt pb pl pr ps pe p mx my mt mb ml mr ms me m -mx -my -mt -mb -ml -mr -m gap space text bg border ' +
  'rounded shadow font leading tracking w h size min-w min-h max-w max-h inset inset-x inset-y top left right ' +
  'bottom -top -left -right -bottom z opacity items justify self col row aspect object overflow cursor ' +
  'transition duration ease delay animate scale rotate -rotate translate-x translate-y -translate-x ' +
  '-translate-y order basis grow shrink divide ring outline fill stroke list whitespace break align place ' +
  'content backdrop blur from via to line-clamp columns scroll snap decoration underline-offset indent ' +
  'drop-shadow grayscale flex grid').split(' ').sort((a, b) => b.length - a.length);
const VALUE_WORDS = ('px auto full screen svh dvh lvh min max fit none xs sm md lg xl 2xl 3xl 4xl 5xl 6xl 7xl ' +
  'center left right start end between around evenly stretch baseline wrap nowrap hidden visible scroll ' +
  'clip cols rows col row transparent current inherit white black bold semibold medium light normal ' +
  'extrabold thin tight snug relaxed loose wide wider widest square video cover contain x y t b l r s e ' +
  'solid dashed dotted double pointer default mono sans serif first last inside outside disc decimal ' +
  'balance pretty ellipsis spin ping pulse bounce').split(' ');
// Families whose prefix alone names a utility, whatever the value.
const OWN_PFX = ['pointer-events', 'will-change', 'appearance'];
// Families whose prefix is also an ordinary component word (`select-wrapper`,
// `table-responsive`): utility-shaped only with one of Tailwind's own values.
const CLOSED = {
  float: 'left right start end none',
  clear: 'left right both start end none',
  select: 'none text all auto',
  resize: 'none x y',
  table: 'auto fixed cell row caption column row-group column-group header-group footer-group',
};
const PALETTE = /^(slate|gray|zinc|neutral|stone|red|orange|amber|yellow|lime|green|emerald|teal|cyan|sky|blue|indigo|violet|purple|fuchsia|pink|rose)-\d/;

function utilityShaped(token, tokens) {
  if (token.includes(':') || token.includes('[')) return true;
  const t = token.replace(/^!|!$/g, '');
  if (BARE.has(t)) return true;
  if (OWN_PFX.some((p) => t.startsWith(p + '-'))) return true;
  for (const [p, values] of Object.entries(CLOSED)) {
    if (t.startsWith(p + '-') && values.split(' ').includes(t.slice(p.length + 1))) return true;
  }
  // PFX is sorted longest first, so the first prefix that matches is the most specific
  // one and decides. A value that is none of the shapes below (`bg-brandx`, a typo of
  // the `--color-brand` token) reads exactly like a component class (`text-block`,
  // `bg-hero`), so it is not utility-shaped: telling the two apart would flag every
  // component class that starts with a utility prefix.
  for (const p of PFX) {
    if (!t.startsWith(p + '-')) continue;
    const v = t.slice(p.length + 1);
    const head = v.split('-')[0].split('/')[0];
    return /^[\d(]/.test(v) || VALUE_WORDS.includes(head) || PALETTE.test(v) || tokens.has(v) || tokens.has(head);
  }
  return false;
}

// Class attribute values, with their line. PHP islands in the HTML become DYN (padded
// with the newlines they held, so line numbers stay true); markup inside PHP strings is
// read from the PHP itself, where a value that breaks out of its string literal
// (`class="a ' . $b . '"`) is literal up to the break and dynamic after it.
function classValues(src) {
  const out = [];
  const islands = [];
  // The replacer's offset is where the island starts in src, so no island is ever
  // located again by searching for its text (which may repeat elsewhere in the file).
  const html = src.replace(/<\?(?:php|=)?[\s\S]*?(?:\?>|$)/g, (block, start) => {
    islands.push({ block, start });
    return DYN + '\n'.repeat((block.match(/\n/g) || []).length);
  });
  for (const m of html.matchAll(/(?<![\w-])class\s*=\s*(?:"([^"]*)"|'([^']*)')/g)) {
    out.push({ value: m[1] ?? m[2], line: lineAt(html, m.index) });
  }
  for (const { block, start } of islands) {
    // A value holding regex syntax comes from a pattern that searches markup, not from markup. A
    // quantifier counts only outside brackets: `w-[calc(var(--gap)*2)]` and `[&:has(a)+*]:mt-2` are
    // utilities, `[a-z]*crumbs` is not.
    const isRegex = (v) => {
      if (/\(\?[:!=<]|\[\^|\\[bdswBDSW]/.test(v)) return true;
      let flat = v, was;
      do { was = flat; flat = flat.replace(/\[[^[\]]*\]/g, '\0'); } while (flat !== was);
      return /[.)\]\0][*+]/.test(flat);
    };
    const patterns = [/(?<![\w-])class\s*=\s*"([^"\\]*)/g, /['"]class['"]\s*=>\s*'([^']*)'/g];
    for (const re of patterns) {
      for (const m of block.matchAll(re)) {
        let v = m[1];
        if (isRegex(v)) continue;
        const brk = v.search(/'|\{\$|\$/);
        if (brk !== -1) v = v.slice(0, brk) + DYN;
        out.push({ value: v, line: lineAt(src, start + m.index) });
      }
    }
    // `echo "<div class=\"p-[" . $x . "px]\">";`: the class value sits in a double-quoted PHP
    // string, so it ends at `\"`; a bare `"` ends the string first and the value goes on.
    for (const m of block.matchAll(/(?<![\w-])class\s*=\s*\\"((?:[^"\\]|\\[^"])*)(\\")?/g)) {
      let v = m[1];
      if (m[2] === undefined) v += DYN;
      else {
        const brk = v.search(/\{\$|\$/);
        if (brk !== -1) v = v.slice(0, brk) + DYN;
      }
      out.push({ value: v, line: lineAt(src, start + m.index) });
    }
  }
  return out;
}

if (rules.includes('classes')) {
  const distDir = join(theme, 'assets/css/dist');
  const dist = existsSync(distDir) ? walk(distDir, '.css') : [];
  if (!dist.length) {
    console.log('SKIP classes: no compiled assets/css/dist/*.css (not a Tailwind theme, or not built yet: run npm run build)');
  } else {
    const compiled = compiledClasses(dist);
    const srcDir = join(theme, 'assets/css/src');
    const tokens = themeTokens(existsSync(srcDir) ? walk(srcDir, '.css') : dist);
    let unverifiable = 0;
    for (const f of phpFiles) {
      if (/^tests[\\/]/.test(rel(f))) continue;
      const src = sources.get(f);
      for (const { value, line } of classValues(src)) {
        for (const token of value.split(/\s+/).filter(Boolean)) {
          const where = `${rel(f)}:${line}`;
          if (ENTITY.test(token)) {
            fail(`${where}: HTML entity inside class token "${token}" (Tailwind matches the raw text, so it emits nothing; write the literal character)`);
            continue;
          }
          if (token.includes(DYN)) {
            if (rules.includes('arbitrary') && dynInBrackets(token)) continue; // the `arbitrary` rule fails it
            unverifiable++;
            // A whole-attribute `<?php echo … ?>` is counted; a token only partly built
            // at runtime (`card--<?php … ?>`) is named, since its literal half is a guess.
            if (token !== DYN) console.log(`CANNOT VERIFY: ${where}: "${token.replaceAll(DYN, '<php>')}" is built at runtime`);
            continue;
          }
          if (token.startsWith('js-') || !utilityShaped(token, tokens)) continue;
          if (!token.includes(':') && !token.includes('[') && /__|--/.test(token)) continue;
          if (!compiled.has(token)) {
            fail(`${where}: "${token}" looks like a Tailwind utility but has no selector in assets/css/dist/*.css (a typo, an unsupported variant, or a stale build)`);
          }
        }
      }
    }
    if (unverifiable) console.log(`classes: ${unverifiable} runtime-built token(s) could not be verified statically`);
  }
}

// True when a runtime-built part of a class token sits inside `[ … ]`.
function dynInBrackets(token) {
  for (let i = token.indexOf(DYN); i !== -1; i = token.indexOf(DYN, i + 1)) {
    if (token.lastIndexOf('[', i) > token.lastIndexOf(']', i)) return true;
  }
  return false;
}

// A view of the PHP inside a comment-stripped source: everything outside `<?php … ?>` is
// blanked (newlines kept) and `?>` becomes `;`. String contents are blanked too, unless
// keepStrings, so a quoted `'$pages = 1'` or `'sprintf('` is not code.
function phpView(src, keepStrings) {
  let out = '';
  let i = 0;
  const n = src.length;
  while (i < n) {
    const open = src.slice(i).search(/<\?(?:php\b|=)?/);
    if (open === -1) {
      out += blank(src.slice(i));
      break;
    }
    out += blank(src.slice(i, i + open));
    i += open;
    const tag = /^<\?(?:php\b|=)?/.exec(src.slice(i))[0];
    out += blank(tag);
    i += tag.length;
    while (i < n) {
      const c = src[i];
      if (c === '?' && src[i + 1] === '>') {
        out += '; ';
        i += 2;
        break;
      }
      const doc = c === '<' ? /^<<<[ \t]*(['"]?)([A-Za-z_]\w*)\1\r?\n/.exec(src.slice(i, i + 80)) : null;
      if (doc) {
        const close = new RegExp(`\n[ \t]*${doc[2]}\\b`).exec(src.slice(i + doc[0].length - 1));
        const stop = close ? i + doc[0].length - 1 + close.index + close[0].length : n;
        out += keepStrings ? src.slice(i, stop) : blank(src.slice(i, stop));
        i = stop;
        continue;
      }
      if (c === "'" || c === '"') {
        let j = i + 1;
        while (j < n && src[j] !== c) j += src[j] === '\\' ? 2 : 1;
        out += keepStrings ? src.slice(i, j + 1) : c + blank(src.slice(i + 1, j)) + (j < n ? c : '');
        i = j + 1;
        continue;
      }
      out += c;
      i++;
    }
  }
  return out;
}

// The arguments of the call whose `(` is at `open`, as source text, split on top-level commas.
function callArgs(text, open) {
  const args = [];
  let depth = 0;
  let start = open + 1;
  for (let i = open; i < text.length; i++) {
    const c = text[i];
    if (c === "'" || c === '"') {
      i++;
      while (i < text.length && text[i] !== c) i += text[i] === '\\' ? 2 : 1;
    } else if (c === '(' || c === '[' || c === '{') {
      depth++;
    } else if (c === ')' || c === ']' || c === '}') {
      depth--;
      if (depth === 0) {
        args.push(text.slice(start, i));
        return args;
      }
    } else if (c === ',' && depth === 1) {
      args.push(text.slice(start, i));
      start = i + 1;
    }
  }
  return args;
}

// Calls to any of `names` (bare or `\name`, not a method, static call, or definition).
// `code` has string contents blanked (same length as `full`), so a name inside a string or
// heredoc is not a call; the arguments are read from `full`, where the strings are intact.
function* calls(code, full, names) {
  const re = new RegExp(`(?<![\\w$:\\\\])(?<!(?<!=)>)\\\\?(?:${names})\\s*\\(`, 'g');
  for (const m of code.matchAll(re)) {
    if (/function\s*&?\s*$/.test(code.slice(Math.max(0, m.index - 20), m.index))) continue;
    yield { index: m.index, args: callArgs(full, m.index + m[0].length - 1) };
  }
}

// ── arbitrary ────────────────────────────────────────────────────────────────
if (rules.includes('arbitrary')) {
  for (const f of phpFiles) {
    for (const { value, line } of classValues(sources.get(f))) {
      for (const token of value.split(/\s+/).filter(Boolean)) {
        if (token.includes(DYN) && dynInBrackets(token)) {
          fail(`${rel(f)}:${line}: PHP inside the brackets of class token "${token.replaceAll(DYN, '<php>')}": Tailwind reads the source, never the output, so it generates nothing, and a script reading el.style does not see it either. Put the value in style="--x:…" and read it with var(--x)`);
        }
      }
    }
  }
}

// ── globals ──────────────────────────────────────────────────────────────────
if (rules.includes('globals')) {
  const MAIN = /^(?:index|home|front-page|singular|attachment|date|search|404|comments|(?:page|single|archive|taxonomy|category|tag|author|header|footer|sidebar)(?:-[^/]*)?)\.php$/;
  const NAMES = 'id|authordata|currentday|currentmonth|page|pages|multipage|numpages|post|posts|wp_query';
  const ASSIGN = new RegExp(`\\$(${NAMES})\\b(?:\\s*\\[[^\\]]*\\])*\\s*(?:\\?\\?|\\*\\*|<<|>>|[-+.*/%|&^])?=(?![=>])`, 'y');
  // header, footer, sidebar and comments templates are loaded through load_template(), a
  // function: only the names it declares `global` are the real globals there.
  const LOADED = /^(?:header|footer|sidebar|comments)(?:-[^/]*)?\.php$/;
  const LOADED_NAMES = new Set(['id', 'post', 'posts', 'wp_query']);
  const DESTRUCT = new RegExp(`^\\$(${NAMES})\\b[^\\[\\]()=;{}]*[\\])]\\s*=(?![=>])`);
  for (const f of phpFiles) {
    const r = rel(f).split('\\').join('/');
    if (!(MAIN.test(r) || /^page-templates\/[^/]+\.php$/.test(r))) continue;
    const src = sources.get(f);
    const view = phpView(src, false);
    const usesSetup = /\bsetup_postdata\s*\(/.test(view);
    const stack = [];
    let fnDepth = 0;
    let pending = false;
    // An arrow function lasts as long as its own expression: `arrow` is the bracket depth it
    // started at (-1 outside one), and it ends at a `,` or `;` of that depth or when a bracket
    // opened before it closes. A block that follows is top level again.
    let arrow = -1;
    let depth = 0;
    const loaded = LOADED.test(r);
    for (let i = 0; i < view.length; i++) {
      const c = view[i];
      if (/[([{]/.test(c)) depth++;
      else if (/[)\]}]/.test(c) && --depth < arrow) arrow = -1;
      else if (/[,;]/.test(c) && depth === arrow) arrow = -1;
      if (c === '{') {
        stack.push(pending);
        if (pending) fnDepth++;
        pending = false;
      } else if (c === '}') {
        if (stack.pop()) fnDepth--;
      } else if (c === ';') {
        pending = false;
      } else if (c === '$') {
        if (fnDepth || arrow !== -1) continue;
        ASSIGN.lastIndex = i;
        let m = ASSIGN.exec(view);
        // `[ $pages, $x ] = f();` and `list( $pages ) = f();`
        if (!m && /(?:list\s*\(|(?<![\w\])$])\s*\[)[^\[\]()=;{}]*$/.test(view.slice(Math.max(0, i - 200), i))) m = DESTRUCT.exec(view.slice(i));
        if (m && loaded && !LOADED_NAMES.has(m[1])) m = null;
        if (m && !(m[1] === 'post' && usesSetup)) {
          fail(`${r}:${lineAt(view, i)}: top-level assignment to the WordPress global $${m[1]} in a template; the_post() and setup_postdata() overwrite it inside the loop, so what you stored is gone or wrong. Use a prefixed local, or move the code into a function`);
        }
      } else if (/[a-z]/.test(c) && !/(?:[\w$\\]|->)$/.test(view.slice(Math.max(0, i - 2), i))) {
        const w = /^(?:function|class|trait|interface)\b/.exec(view.slice(i, i + 10));
        if (w && view.slice(Math.max(0, i - 2), i) !== '::') pending = true;
        else if (/^fn\s*[&(]/.test(view.slice(i, i + 6)) && arrow === -1) arrow = depth;
      }
    }
  }
}

// ── sprintf ──────────────────────────────────────────────────────────────────
if (rules.includes('sprintf')) {
  const FIELD = /^(?:\(\s*\w+\s*\)\s*|(?:trim|strval|wp_kses_post|esc_html|esc_attr|wp_strip_all_tags)\s*\(\s*)*\\?(?!acf_get_field)[a-z0-9_]*(?:get_field|get_sub_field|get_option|get_theme_mod|get_post_meta|get_term_meta)\s*\(/i;
  for (const f of phpFiles) {
    const src = sources.get(f);
    const view = phpView(src, true);
    for (const { index, args } of calls(phpView(src, false), view, 'sprintf|printf|vsprintf|vprintf')) {
      if (args.length && FIELD.test(args[0].trim())) {
        fail(`${rel(f)}:${lineAt(src, index)}: the format string of ${/\w+/.exec(view.slice(index))[0]}() comes straight from an editable field; an editor typing "100%" makes it throw a ValueError on PHP 8 and the page goes down. Fill only the known placeholders with str_replace() or strtr()`);
      }
    }
  }
}

// ── wpdate ───────────────────────────────────────────────────────────────────
if (rules.includes('wpdate')) {
  const ZONE = /\b(?:UTC|GMT)\b|[+-]\d{2}:\d{2}\b|\d\d(?:\.\d+)?Z\b|[+-]\d{4}\b|\b[A-Z][a-z]+\/[A-Z][A-Za-z_]+/;
  // A time literal with something appended (`' 12:00 ' . $tz`), or a `*_gmt` source: a zone
  // may be there, so the rule does not guess.
  const ZONE_APPENDED = /['"][^'"]*\d{1,2}:\d{2}[^'"]*['"]\s*\.\s*[$\w(]/;
  const GMT_SOURCE = /_gmt\b|\bgmt_/i;
  for (const f of phpFiles) {
    const src = sources.get(f);
    const view = phpView(src, true);
    for (const { index, args } of calls(phpView(src, false), view, 'wp_date')) {
      const m = /^(?:\(\s*\w+\s*\)\s*)*\\?strtotime\s*\(/i.exec((args[1] ?? '').trim());
      if (!m) continue;
      const trimmed = args[1].trim();
      const inner = callArgs(trimmed, m[0].length - 1)[0] ?? '';
      if (!/[$(]/.test(inner)) continue; // `strtotime( 'now' )`: nothing to shift
      const literals = [...inner.matchAll(/'(?:[^'\\]|\\.)*'|"(?:[^"\\]|\\.)*"/g)].map((l) => l[0]);
      if (literals.some((l) => ZONE.test(l)) || ZONE_APPENDED.test(inner) || GMT_SOURCE.test(inner)) continue;
      fail(`${rel(f)}:${lineAt(src, index)}: wp_date() of strtotime( … ) with no zone: WordPress sets PHP to UTC, so a date-only value is midnight UTC and prints the previous day west of UTC. Use strtotime( $x . ' 12:00:00 UTC' ) for a date-only value, or a DateTimeImmutable with wp_timezone()`);
    }
  }
}

// ── widgets ──────────────────────────────────────────────────────────────────
if (rules.includes('widgets')) {
  // The script entries: --entry alone when given; else every .js/.ts path a package.json
  // script passes to `wp-scripts build|start`, plus the starter's assets/js/src/index.js when
  // it exists. A module counts when ANY of them imports it, so a theme with an extra blocks
  // build, or a path other than the first, is not failed for the wrong entry.
  const DEFAULT_ENTRY = 'assets/js/src/index.js';
  const candidates = [];
  const addCandidate = (rel, how) => {
    if (rel && !candidates.some((c) => c.rel === rel)) candidates.push({ rel, how });
  };
  if (entryArg) addCandidate(entryArg, '--entry');
  else {
    try {
      const pkg = JSON.parse(readFileSync(join(theme, 'package.json'), 'utf8'));
      for (const cmd of Object.values(pkg.scripts ?? {})) {
        for (const call of String(cmd).matchAll(/\bwp-scripts\s+(?:build|start)\b([^&|;\n]*)/g)) {
          for (const tok of call[1].split(/\s+/)) if (/^[^\s-][^\s]*\.(?:m?[jt]sx?)$/.test(tok)) addCandidate(tok, 'package.json');
        }
      }
    } catch {
      /* no package.json, or not JSON: the default applies */
    }
    if (existsSync(join(theme, DEFAULT_ENTRY))) addCandidate(DEFAULT_ENTRY, 'default');
    if (!candidates.length) addCandidate(DEFAULT_ENTRY, 'default');
  }
  const entries = candidates.map((c) => ({
    ...c,
    index: existsSync(join(theme, c.rel)) ? readFileSync(join(theme, c.rel), 'utf8') : '',
    dir: dirname(c.rel),
  }));
  const entryNote = entries
    .map((e) => (existsSync(join(theme, e.rel)) ? `${e.rel} (from ${e.how})` : `${e.rel} (from ${e.how}; the file does not exist, pass --entry <js-file> relative to the theme)`))
    .join(', ');
  const needs = [
    { name: 'tabs', marker: /role\s*=\s*["']tab["']/, module: /import\s[^;]*['"]\.\/tabs(\.js)?['"]/ },
    { name: 'accordion', marker: /data-accordion-trigger/, module: /import\s[^;]*['"]\.\/accordion(\.js)?['"]/ },
    { name: 'directory-filter', marker: /data-directory[\s>=]/, module: /import\s[^;]*['"]\.\/directory-filter(\.js)?['"]/ },
  ];
  for (const n of needs) {
    const users = phpFiles.filter((f) => n.marker.test(sources.get(f)));
    if (!users.length) continue;
    if (!entries.some((e) => n.module.test(e.index) && existsSync(join(theme, e.dir, `${n.name}.js`)))) {
      fail(`${users.map(rel).join(', ')} carry ${n.name} markup but the script entries searched, ${entryNote}, does not import ./${n.name}.js next to it`);
    }
  }
}

if (failures) {
  console.log(`FAIL: ${failures} finding(s)`);
  process.exit(1);
}
console.log(`PASS: ${rules.join(', ')}`);
