#!/usr/bin/env bash
# Theme code that broke outside the one case it was written for: every page a fatal error with
# ACF off, a scene with no video shifting the clips of the rest, a skip link that scrolled and
# left the keyboard behind, and HTML entities in the text agents read.
set -euo pipefail
cd "$(dirname "$0")/../.."
. tests/lib/assert.sh
require_tool php node
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT

# --- the field helpers with the field plugin off, in both i18n models of both starters ---
cat > "$T/run.php" <<'PHP'
<?php
define( 'ABSPATH', '/' );
function add_action() {} function add_filter() {} function is_admin() { return false; } function home_url( $p = '/' ) { return 'https://x.test' . $p; }
function is_ssl() { return true; } function sanitize_text_field( $s ) { return $s; } function get_option( $k, $d = false ) { return $d; }
function get_the_ID() { return 1; } function headers_sent_stub() {}
require $argv[1];
$ok = true;
if ( function_exists( 'demo_get_field' ) ) { $ok = null === demo_get_field( 'x', 'option' ) && array() === demo_get_repeater( 'x' ) && null === demo_get_sub_field( 'x' ); }
elseif ( function_exists( 'demo_setting' ) ) { $ok = '' === demo_setting( 'x' ); }
else { echo "no helper found\n"; exit( 1 ); }
echo $ok ? 'ok' : 'a helper returned something with the plugin off';
PHP
for f in starter-theme/__tailwind__/inc/i18n.php starter-theme/_i18n-variants/__tailwind__.php starter-theme/__cinematic__/inc/i18n.php starter-theme/_i18n-variants/__cinematic__.php; do
  sed -e 's/__starter__/demo/g' -e 's/__STARTER__/DEMO/g' "$f" > "$T/i18n.php"
  out=$(php -d display_errors=1 "$T/run.php" "$T/i18n.php" 2>&1) || fail "$f is fatal with the field plugin off: $(grep -m1 -i 'fatal\|no helper' <<<"$out")"
  [ "$(tail -n 1 <<<"$out")" = ok ] || fail "$f: $out"
done
[ "$(grep -Ec "[^_]get_field\(" starter-theme/__tailwind__/inc/cf7-helpers.php)" = 2 ] \
  || fail "cf7-helpers.php calls get_field() outside its guarded reader"

# --- the engine's slots: one per scene, by data-idx ---
js=starter-theme/__cinematic__/assets/js/cinematic-engine.js
fn=$(awk '/^  const byScene  = sel => \{/{f=1} f{print} f&&/^  \};/{exit}' "$js")
[ -n "$fn" ] || fail "$js no longer maps videos and canvases to their scene"
node -e '
  const scenes = [0, 1, 2, 3];
  const el = (idx) => ({ dataset: { idx: String(idx) } });
  const document = { querySelectorAll: () => [el(0), el(2), el(3), el(9)] };
  eval(process.argv[1].replace("const byScene", "globalThis.byScene"));
  const got = byScene(".stage__v").map((e) => e && e.dataset.idx).join();
  if (got !== "0,,2,3") { console.error("slots: " + got); process.exit(1); }' "$fn" || fail "a scene with no video shifts the ones after it"
need_token "$js" "const videos   = byScene('.stage__v');"
need_token "$js" "const canvases = byScene('.stage__c');"

# --- an in-page link moves the focus, not only the page ---
need_token "$js" "el.focus({ preventScroll: true });" "the skip link scrolls and leaves the keyboard where it was"

# --- agentic surfaces: text, not HTML, and never in a page cache ---
a=templates/agentic/agentic.php
sed -e 's/__prefix__/demo/g' -e 's/__SITE_TYPE__/content/g' "$a" > "$T/agentic.php"
out=$(php -r '
  define( "ABSPATH", "/" ); $hooks = array();
  function add_action( $h, $f, $p = 10 ) {} function add_filter( $h, $f, $p = 10 ) {}
  function wp_json_encode( $d, $f = 0 ) { return json_encode( $d, $f ); }
  function nocache_headers() {}
  require $argv[1];
  echo demo_plain( "Smith &amp; Sons&#8217;" ), "|", demo_jsonld( array( "a" => array( "name" => "Q &amp; A &lt;/script&gt;" ) ) ), "|";
  demo_no_page_cache(); echo DONOTCACHEPAGE ? "nocache" : "";' "$T/agentic.php")
case "$out" in "Smith & Sons’|"*'Q \u0026 A \u003C/script\u003E'*'|nocache') ;; *) fail "the agentic text helpers gave: $out" ;; esac
[ "$(grep -c 'nocache_headers();' "$a")" = 1 ] || fail "$a answers by a route that a page cache may store"
need_token "$a" "__( 'Home', 'default' )" "the breadcrumb says Home in every language"
echo "PASS: theme code holds without its plugins, its videos and its defaults"
