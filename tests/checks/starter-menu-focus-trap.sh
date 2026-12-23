#!/usr/bin/env bash
# The tailwind starter's mobile menu closed on Escape and gave the focus back, but Tab walked
# out of the open menu into the page it covered: links a keyboard visitor could not see. Every
# new theme shipped the failure that the audit reports as A11Y-031 (CRITICAL).
# The real initMobileMenu runs here in Chromium: an open menu that covers the page keeps Tab
# and Shift+Tab between its button and its visible links, a menu in the page flow does not,
# nor does a closed one or one left open once the button is gone (the desktop bar).
set -euo pipefail
cd "$(dirname "$0")/../.."
. tests/lib/assert.sh

js=starter-theme/__tailwind__/assets/js/src/index.js
need_token "$js" "event.key !== 'Tab'" "$js does not handle Tab in the open mobile menu"
need_token "$js" "coversPage()" "$js traps the focus without asking whether the menu covers the page"

no_browser() {
  [ "${CHECKS_REQUIRE_BROWSER:-0}" = 1 ] && fail "CHECKS_REQUIRE_BROWSER=1 and $1"
  skip "the focus trap was not exercised in a browser: $1"
}
command -v node >/dev/null || no_browser "no node"
chrome=$(node bin/lib/browsers.mjs chromium 2>/dev/null) || no_browser "no existing Chromium"
if [ -z "${PLAYWRIGHT_CORE:-}" ] && ! node -e "import('playwright-core')" >/dev/null 2>&1; then
  no_browser "no playwright-core"
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sed -n '/^const initMobileMenu = /,/^};$/p' "$js" > "$tmp/menu.js"
[ -s "$tmp/menu.js" ] || fail "could not take initMobileMenu out of $js"

# From stdin, so that a bare `playwright-core` resolves from the repo and not from $tmp.
CHROME="$chrome" MENU_JS="$tmp/menu.js" node --input-type=module - <<'JS' || fail "the open mobile menu does not hold the focus as it should (above)"
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
const { CHROME: executablePath, MENU_JS: source } = process.env;
const core = process.env.PLAYWRIGHT_CORE ? pathToFileURL(resolve(process.env.PLAYWRIGHT_CORE, 'index.mjs')).href : 'playwright-core';
const { chromium } = await import(core);
const browser = await chromium.launch({ executablePath });
const page = await browser.newPage();
let bad = 0;
const eq = (what, got, want) => { if (got !== want) { bad++; console.log(`${what}: got ${got}, want ${want}`); } };

// The button sits after the menu, with a link between them, so the browser's own order is
// never the right one by accident.
const open = async (menuStyle) => {
  await page.setContent(`<style>.hidden{display:none!important}#covered,#after{position:static}</style>
    <a id="covered" href="#x">covered</a>
    <div class="mobile-menu hidden" style="${menuStyle}">
      <a id="one" href="#1">one</a>
      <a id="gone" href="#g" style="display:none">gone</a>
      <a id="veiled" href="#v" style="visibility:hidden">veiled</a>
      <button id="off" disabled>off</button>
      <a id="two" href="#2" style="position:fixed;top:60px">two</a>
      <a id="skipped" href="#s" tabindex="-1">skipped</a>
    </div>
    <a id="between" href="#b">between</a>
    <button class="menu-toggle" id="toggle" aria-expanded="false" style="position:relative;z-index:9">menu</button>
    <a id="after" href="#a">after</a>`);
  await page.evaluate(`${readFileSync(source, 'utf8')}\ninitMobileMenu();`);
  await page.click('#toggle');
};
const walk = async (keys) => {
  const seen = [];
  for (const k of keys) { await page.keyboard.press(k); seen.push(await page.evaluate(() => document.activeElement.id || 'body')); }
  return seen.join(' ');
};
const T = 'Tab', S = 'Shift+Tab';
for (const position of ['fixed', 'absolute']) {
  const style = `position:${position};top:30px;left:0;width:100%;height:80%`;
  await open(style);
  eq(`${position}, Tab`, await walk([T, T, T, T]), 'one two toggle one');
  await open(style);
  eq(`${position}, Shift+Tab`, await walk([S, S, S, S]), 'two one toggle two');
  await page.focus('#covered');
  eq(`${position}, Tab from the covered page`, await walk([T]), 'one');
  await page.focus('#covered');
  eq(`${position}, Shift+Tab from the covered page`, await walk([S]), 'two');
  // A submenu opened after the menu joins the round.
  await page.evaluate(() => { document.getElementById('gone').style.display = ''; });
  await page.focus('#toggle');
  eq(`${position}, a link shown later`, await walk([T, T, T, T]), 'one gone two toggle');
  await page.focus('#one');
  eq(`${position}, Escape`, await walk(['Escape', T]), 'toggle after');
  await open(style);
  await page.evaluate(() => { document.getElementById('toggle').style.display = 'none'; document.getElementById('two').focus(); });
  eq(`${position}, the button is gone`, await walk([T]), 'between');
}
// The browser reports a box and `visible` for what a closed <details> hides.
await open('position:fixed;top:30px');
await page.evaluate(() => { document.querySelector('.mobile-menu').insertAdjacentHTML('beforeend', '<details><summary id="more">more</summary><a id="folded" href="#f">folded</a></details>'); });
eq('a closed submenu, Tab', await walk([T, T, T, T]), 'one two more toggle');
eq('a closed submenu, Shift+Tab', await walk([S]), 'more');
await page.evaluate(() => { document.querySelector('details').open = true; });
eq('an open submenu', await walk([T, T]), 'folded toggle');

// wrap: put the menu and its button inside a box, with <main> inside it or beside it.
const wrap = (style, holdsMain) => page.evaluate(([css, inside]) => {
  const box = document.createElement('div');
  box.style.cssText = css;
  document.body.prepend(box);
  box.append(document.querySelector('.mobile-menu'), document.getElementById('toggle'));
  const main = document.createElement('main');
  main.append(document.getElementById('covered'));
  (inside ? box : document.body).append(main);
  document.getElementById('toggle').focus();
}, [style, holdsMain]);
await open('position:static');
await wrap('position:fixed;top:0', false);
eq('in the flow of a fixed header', await walk([T, T, T]), 'one two toggle');
await open('position:static');
await wrap('position:fixed;top:0;height:100%', true);
eq('in the flow of a fixed page wrapper', await walk([T]), 'covered');

await open('position:static');
eq('in the page flow', await walk([T]), 'after');
await page.focus('#two');
eq('in the page flow, last link', await walk([T]), 'between');
await open('position:fixed;top:30px');
await page.evaluate(() => { for (const el of document.querySelectorAll('.mobile-menu > *')) el.remove(); });
eq('a menu with nothing to focus', await walk([T]), 'after');
await browser.close();
process.exit(bad ? 1 : 0);
JS
echo PASS
