#!/usr/bin/env bash
# Polylang prints hreflang x-default only on the front page (and only when the default
# language has a URL prefix), so an inner page named its translations and no fallback. Both
# Polylang i18n variants of the starter filter pll_rel_hreflang_attributes to add it. The
# filter callback is extracted from each variant and run against stubbed Polylang functions.
# Also pins that the Rank Math 404 title is no longer seeded as English on every site.
set -euo pipefail
. "$(dirname "$0")/../lib/assert.sh"
require_tool php
cd "$(dirname "$0")/../.."

for st in __tailwind__ __cinematic__; do
  f=starter-theme/_i18n-variants/$st.php
  grep -qF "add_filter('pll_rel_hreflang_attributes', '__starter___hreflang_x_default');" "$f" \
    || fail "$f does not hook pll_rel_hreflang_attributes"
  out=$(php -d error_reporting=E_ALL -d display_errors=1 -r '
$src = file_get_contents($argv[1]);
if (!preg_match("/^function __starter___hreflang_x_default\(.*?^}\n/ms", $src, $m)) { echo "callback not found\n"; exit(1); }
eval($m[0]);
$fail = 0;
function check($label, $got, $want) { global $fail; if ($got !== $want) { echo "MISMATCH [$label] got: " . var_export($got, true) . " want: " . var_export($want, true) . "\n"; $fail = 1; } }
function pll_default_language($f = "slug") { return "locale" === $f ? "es_ES" : "es"; }
function pll_home_url($l) { return "https://example.test/" . $l . "/"; }
$inner = array("es" => "https://example.test/pagina/", "en" => "https://example.test/en/page/");
check("added from default entry", __starter___hreflang_x_default($inner)["x-default"], "https://example.test/pagina/");
$set = $inner + array("x-default" => "https://example.test/");
check("kept when set", __starter___hreflang_x_default($set)["x-default"], "https://example.test/");
check("locale key", __starter___hreflang_x_default(array("es-ES" => "https://example.test/a/", "en" => "x"))["x-default"], "https://example.test/a/");
check("falls back to home", __starter___hreflang_x_default(array("en" => "x"))["x-default"], "https://example.test/es/");
check("non array", __starter___hreflang_x_default(null), null);
exit($fail);
' "$f" 2>&1) || fail "$f behaviour:"$'\n'"$out"
done

grep -qF 'pll_rel_hreflang_attributes' skills/wp-polylang/SKILL.md || fail "wp-polylang SKILL.md does not document the x-default filter"
grep -qF 'no `x-default`' agents/wp-audit-seo.md || fail "SEO-041 has no x-default sub-point"
for f in agents/wp-audit-rankmath.md skills/wp-audit-seo-standards/references/seeding-commands.md; do
  grep -qE "404_title.*'Page Not Found" "$f" && fail "$f seeds the 404 title in English on every site"
  grep -qF "404 title in the primary language" "$f" || fail "$f does not seed 404_title in the primary language"
done
echo PASS
