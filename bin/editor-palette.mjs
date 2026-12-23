#!/usr/bin/env node
/**
 * editor-palette.mjs: give the block editor the theme's own colours.
 *
 * The colours of a generated theme live in the `@theme` block of
 * assets/css/src/tailwindcss/main.css, which the editor never reads: whoever edits a page is
 * offered WordPress's default swatches and types the brand colour by hand. This writes those
 * tokens to inc/editor-palette.php, which inc/theme-setup.php passes to
 * add_theme_support( 'editor-color-palette' ).
 *
 * Not theme.json on purpose. Measured on WordPress 7.2 with this starter: a theme.json holding
 * only `settings` makes core stop printing the inner container of every group block, so the
 * page's markup changes. The theme support adds the palette's classes and nothing else.
 *
 * Usage:
 *   editor-palette.mjs <theme-dir>            write inc/editor-palette.php
 *   editor-palette.mjs <theme-dir> --check    write nothing; exit 1 when it is out of date
 *
 * Exit: 0 written or up to date, 1 out of date (--check), 2 no main.css or no @theme block to
 * read, 3 crash, 64 usage.
 */
import './lib/stdio-blocking.mjs';
import fs from 'node:fs';
import path from 'node:path';
import { blankCss } from './lib/css-rules.mjs';

const CSS = 'assets/css/src/tailwindcss/main.css';
const OUT = 'inc/editor-palette.php';

function die(code, msg) {
  console.error(`editor-palette: ${msg}`);
  process.exit(code);
}

/** `--color-*` declarations of every @theme block, in order; a later one replaces the value. */
function colorTokens(css) {
  const text = blankCss(css);
  const tokens = new Map();
  let blocks = 0;
  for (const m of text.matchAll(/@theme\b[^{;]*\{/g)) {
    blocks++;
    const start = m.index + m[0].length;
    let depth = 1;
    let end = start;
    for (; end < text.length && depth > 0; end++) {
      if (text[end] === '{') depth++;
      else if (text[end] === '}') depth--;
    }
    for (const d of text.slice(start, end).matchAll(/(?:^|[;{}\s])--color-([\w-]+)\s*:\s*([^;}]+)/g))
      tokens.set(d[1], d[2].trim().replace(/\s+/g, ' '));
  }
  return { blocks, tokens };
}

/**
 * The swatches. An alias (`var(--color-ink)`) of a token that is itself a swatch is the same
 * colour twice, so it is left out; a keyword or a value built from something this file does not
 * define has no fixed colour to show.
 */
function palette(tokens) {
  const swatches = [];
  const skipped = [];
  for (const [slug, value] of tokens) {
    if (/^(initial|inherit|unset|revert|transparent|currentcolor|none)$/i.test(value)) continue;
    const alias = value.match(/^var\(\s*--color-([\w-]+)\s*(?:,[^)]*)?\)$/);
    if (alias && tokens.has(alias[1])) continue;
    if (/var\(/.test(value)) skipped.push(`--color-${slug}: ${value}`);
    else swatches.push({ name: name(slug), slug, color: value });
  }
  return { swatches, skipped };
}

const name = (slug) => {
  const words = slug.split(/[-_]+/).filter(Boolean).join(' ');
  return words.charAt(0).toUpperCase() + words.slice(1);
};
const php = (s) => `'${s.replace(/\\/g, '\\\\').replace(/'/g, "\\'")}'`;

function render(swatches) {
  const rows = swatches.map(
    (s) => `    array('name' => ${php(s.name)}, 'slug' => ${php(s.slug)}, 'color' => ${php(s.color)}),\n`,
  );
  return `<?php
/**
 * Colours offered by the block editor, read by inc/theme-setup.php.
 *
 * Generated from the @theme block of ${CSS}: change the
 * colours there and run the plugin's bin/editor-palette.mjs again.
 */

if (!defined('ABSPATH')) {
    exit;
}

return array(
${rows.join('')});
`;
}

function main() {
  const args = process.argv.slice(2);
  const check = args.includes('--check');
  const dirs = args.filter((a) => a !== '--check');
  if (dirs.length !== 1 || dirs[0].startsWith('-')) die(64, 'usage: editor-palette.mjs <theme-dir> [--check]');
  const src = path.join(dirs[0], CSS);
  if (!fs.existsSync(src)) die(2, `${src} does not exist`);
  const { blocks, tokens } = colorTokens(fs.readFileSync(src, 'utf8'));
  if (!blocks) die(2, `${src} has no @theme block`);

  const { swatches, skipped } = palette(tokens);
  for (const s of skipped) console.error(`editor-palette: left out, no fixed colour: ${s}`);
  const out = path.join(dirs[0], OUT);
  const want = render(swatches);
  const have = fs.existsSync(out) ? fs.readFileSync(out, 'utf8') : null;
  if (have === want) return console.log(`editor-palette: ${OUT} is up to date (${swatches.length} colours)`);
  if (check) die(1, `${OUT} ${have === null ? 'does not exist' : 'does not match the @theme colours'}; run editor-palette.mjs ${dirs[0]}`);
  fs.mkdirSync(path.dirname(out), { recursive: true });
  fs.writeFileSync(out, want);
  console.log(`editor-palette: wrote ${OUT} (${swatches.length} colours)`);
}

try {
  main();
} catch (e) {
  die(3, e.stack || e.message);
}
