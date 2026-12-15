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
function pll_default_language($f = "slug") { return "w3c" === $f ? $GLOBALS["w3c"] : "esp"; }
function pll_languages_list($a = array()) { return $GLOBALS["site"]; }
function pll_the_languages($a = array()) {
  if (empty($a["raw"]) || !isset($a["hide_if_empty"]) || $a["hide_if_empty"]) { echo "switcher called without raw / hide_if_empty=0\n"; exit(1); }
  return $GLOBALS["raw"];
}
$U = "https://example.test/";
$GLOBALS["site"] = array("es-ES", "en-US");
$GLOBALS["raw"] = array();
$GLOBALS["w3c"] = "es-ES";
// slug "esp" differs from the code; the list is keyed by the reduced w3c "es".
check("slug differs from code", __starter___hreflang_x_default(array("es" => $U."pagina/", "en" => $U."en/page/"))["x-default"], $U."pagina/");
check("kept when set", __starter___hreflang_x_default(array("es" => $U."a/", "x-default" => $U))["x-default"], $U);
// Two languages share the part: keys are the full codes, and the default is es-ES, not es-MX.
check("shared language part", __starter___hreflang_x_default(array("es-MX" => $U."mx/", "es-ES" => $U."es/", "en" => $U."en/"))["x-default"], $U."es/");
// Same part shared, default is the other one.
$GLOBALS["w3c"] = "es-MX";
check("shared part, other default", __starter___hreflang_x_default(array("es-MX" => $U."mx/", "es-ES" => $U."es/"))["x-default"], $U."mx/");
// A WP locale with a variant: the key is the w3c, never the WP locale (de_DE_formal).
$GLOBALS["w3c"] = "de-DE";
check("formal locale", __starter___hreflang_x_default(array("de" => $U."de/", "en" => $U."en/"))["x-default"], $U."de/");
$GLOBALS["w3c"] = "es-ES";
check("no default version, none added", __starter___hreflang_x_default(array("en" => "x")), array("en" => "x"));
// The site has es-ES (default) and es-MX. Polylang cuts the key to "es" whenever only one of
// them has this page, so "es" may be the Mexican page: the switcher data says which.
$GLOBALS["site"] = array("es-ES", "es-MX", "en-US");
$GLOBALS["raw"] = array("esp" => array("no_translation" => true), "mx" => array("no_translation" => false));
$only_mx = array("es" => $U."mx/pagina/", "en" => $U."en/page/");
check("short key of another language", __starter___hreflang_x_default($only_mx), $only_mx);
$GLOBALS["raw"] = array("esp" => array("no_translation" => false), "mx" => array("no_translation" => true));
check("short key of the default", __starter___hreflang_x_default(array("es" => $U."pagina/", "en" => $U."en/page/"))["x-default"], $U."pagina/");
$GLOBALS["raw"] = array();
check("owner of the short key unknown", __starter___hreflang_x_default($only_mx), $only_mx);
check("non array", __starter___hreflang_x_default(null), null);
exit($fail);
' "$f" 2>&1) || fail "$f behaviour:"$'\n'"$out"
done

grep -qF 'pll_rel_hreflang_attributes' skills/wp-polylang/SKILL.md || fail "wp-polylang SKILL.md does not document the x-default filter"
grep -qF '$hreflangs[pll_default_language()]' skills/wp-polylang/SKILL.md && fail "wp-polylang SKILL.md keys the hreflang list by language slug; Polylang keys it by w3c code"
grep -qF 'no `x-default`' agents/wp-audit-seo.md || fail "SEO-041 has no x-default sub-point"
# The 404 title seed is a runnable block: run it with a stub wp that evals the PHP.
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cat > "$work/wp" <<'STUB'
#!/usr/bin/env bash
[ "$1" = eval ] || exit 2
php -d display_errors=1 -r 'function get_option($n, $d = null) { return array(); } function get_bloginfo($k = "") { return "Site"; } function update_option($n, $v) { echo "T404=" . $v["404_title"] . "\n"; }'" $2"
STUB
chmod +x "$work/wp"
for f in agents/wp-audit-rankmath.md skills/wp-audit-seo-standards/references/seeding-commands.md; do
  grep -qE "404_title.*'Page Not Found" "$f" && fail "$f seeds the 404 title in English on every site"
  awk '/^```bash/{b="";inb=1;next} /^```/{if(inb&&b~/SEED_404_TITLE/){print b;exit} inb=0} inb{b=b $0 "\n"}' "$f" > "$work/block.sh"
  [ -s "$work/block.sh" ] || fail "$f has no runnable 404 title block reading SEED_404_TITLE"
  # Unset or a placeholder: refuses, writes nothing.
  for v in UNSET '<translated 404 title>'; do
    if [ "$v" = UNSET ]; then r=$(env -u SEED_404_TITLE WP="$work/wp" bash "$work/block.sh" 2>&1 || true); else r=$(SEED_404_TITLE="$v" WP="$work/wp" bash "$work/block.sh" 2>&1 || true); fi
    case "$r" in *T404=*) fail "$f seeded the 404 title with SEED_404_TITLE='$v'" ;; esac
  done
  r=$(SEED_404_TITLE="Página no encontrada, l'adresse" WP="$work/wp" bash "$work/block.sh" 2>&1) || fail "$f block failed with a title holding an apostrophe: $r"
  case "$r" in *"T404=Página no encontrada, l'adresse %sep% %sitename%"*) : ;; *) fail "$f did not seed the given title: $r" ;; esac
done
echo PASS
