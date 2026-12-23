#!/usr/bin/env bash
# The A11Y-031 fix that the accessibility audit hands out is code that ends up in client themes.
# It picked the first and last control with offsetParent, which is null on a visible
# position: fixed control and set on a visibility: hidden one, so Tab left the open overlay.
# The example is taken out of the document and runs here in Chromium.
set -euo pipefail
cd "$(dirname "$0")/../.."
. tests/lib/assert.sh

doc=agents/wp-audit-a11y.md
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
awk '/^\*\*A11Y-031 fix/{f=1; next} f && /^```js$/{p=1; next} p && /^```$/{exit} p' "$doc" > "$tmp/trap.js"
[ -s "$tmp/trap.js" ] || fail "could not take the A11Y-031 example out of $doc"
need_token "$tmp/trap.js" "e.key !== 'Tab'" "the A11Y-031 example in $doc does not handle Tab"
need_token "$tmp/trap.js" ".filter(canFocus)" "the A11Y-031 example in $doc does not filter its controls with canFocus"

no_browser() {
  [ "${CHECKS_REQUIRE_BROWSER:-0}" = 1 ] && fail "CHECKS_REQUIRE_BROWSER=1 and $1"
  skip "the A11Y-031 example was not exercised in a browser: $1"
}
command -v node >/dev/null || no_browser "no node"
chrome=$(node bin/lib/browsers.mjs chromium 2>/dev/null) || no_browser "no existing Chromium"
if [ -z "${PLAYWRIGHT_CORE:-}" ] && ! node -e "import('playwright-core')" >/dev/null 2>&1; then
  no_browser "no playwright-core"
fi

# From stdin, so that a bare `playwright-core` resolves from the repo and not from $tmp.
CHROME="$chrome" TRAP_JS="$tmp/trap.js" node --input-type=module - <<'JS' || fail "the A11Y-031 example does not hold the focus in an open overlay (above)"
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
const { CHROME: executablePath, TRAP_JS } = process.env;
const source = readFileSync(TRAP_JS, 'utf8');
const core = process.env.PLAYWRIGHT_CORE ? pathToFileURL(resolve(process.env.PLAYWRIGHT_CORE, 'index.mjs')).href : 'playwright-core';
const { chromium } = await import(core);
const browser = await chromium.launch({ executablePath });
const page = await browser.newPage();
let bad = 0;
const eq = (what, got, want) => { if (got !== want) { bad++; console.log(`${what}: got ${got}, want ${want}`); } };

// `inside` is the overlay's content; a link of the page behind sits on each side of it.
const open = async (inside, focus = 'trigger') => {
  await page.setContent(`<button id="trigger">open</button><a id="before" href="#b">before</a>
    <div id="overlay" tabindex="-1" style="position:fixed;inset:40px 0 0">${inside}</div>
    <a id="after" href="#a">after</a>`);
  await page.evaluate(`(() => {
    const overlay = document.getElementById('overlay');
    const trigger = document.getElementById('trigger');
    const closeOverlay = () => { overlay.hidden = true; };
    ${source}
  })()`);
  await page.focus(`#${focus}`);
};
const walk = async (keys) => {
  const seen = [];
  for (const k of keys) { await page.keyboard.press(k); seen.push(await page.evaluate(() => document.activeElement.id || 'body')); }
  return seen.join(' ');
};
const T = 'Tab', S = 'Shift+Tab';
const one = '<a id="one" href="#1">one</a>', two = '<button id="two">two</button>';
const both = async (what, inside, forward, back) => {
  await open(inside);
  eq(`${what}, Tab`, await walk(forward.map(() => T)), forward.join(' '));
  await open(inside);
  eq(`${what}, Shift+Tab`, await walk(back.map(() => S)), back.join(' '));
};

await both('plain controls', one + two, ['one', 'two', 'one'], ['two', 'one', 'two']);
const pinned = '<button id="pin" style="position:fixed;top:60px;right:0">close</button>';
await both('a fixed last control', one + two + pinned, ['one', 'two', 'pin', 'one'], ['pin', 'two', 'one', 'pin']);
await both('a fixed first control', pinned + one + two, ['pin', 'one', 'two', 'pin'], ['two', 'one', 'pin', 'two']);
for (const [what, off] of [
  ['visibility: hidden', '<a href="#v" style="visibility:hidden">x</a>'],
  ['display: none', '<a href="#n" style="display:none">x</a>'],
  ['disabled', '<button disabled>x</button>'],
  ['a disabled fieldset', '<fieldset disabled><input></fieldset>'],
  ['inert', '<div inert><a href="#i">x</a></div>'],
  ['tabindex="-1"', '<a href="#t" tabindex="-1">x</a>'],
]) {
  await both(`${what} at both ends`, off + one + two + off, ['one', 'two', 'one'], ['two', 'one', 'two']);
}
const fold = '<details><summary id="more">more</summary><a id="folded" href="#f">folded</a></details>';
await both('a closed <details>', one + fold, ['one', 'more', 'one'], ['more', 'one', 'more']);
await page.evaluate(() => { document.querySelector('details').open = true; });
await page.focus('#more');
eq('a <details> opened later', await walk([T, T]), 'folded one');

// Focusable, and in no list of selectors: what follows it must stay within reach.
for (const [what, extra] of [
  ['an editable block', '<div id="extra" contenteditable>x</div>'],
  ['a scrolling box', '<div id="extra" style="height:40px;overflow:auto"><p style="height:200px">x</p></div>'],
]) {
  await both(`${what} between two controls`, one + extra + two, ['one', 'extra', 'two', 'one'], ['two', 'extra', 'one', 'two']);
}

const heading = '<h2 id="title" tabindex="-1">title</h2>';
await open(heading + one + two, 'title');
eq('a heading focused on open, Tab', await walk([T]), 'one');
await open(heading + one + two, 'title');
eq('a heading focused on open, Shift+Tab', await walk([S]), 'two');
await open(one + two, 'overlay');
eq('the overlay itself, Tab', await walk([T]), 'one');
await open(one + two, 'overlay');
eq('the overlay itself, Shift+Tab', await walk([S]), 'two');

await open(one + two, 'one');
eq('Escape gives the focus back and frees Tab', await walk(['Escape', T]), 'trigger before');
await browser.close();
process.exit(bad ? 1 : 0);
JS
echo PASS
