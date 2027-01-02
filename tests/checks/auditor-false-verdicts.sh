#!/usr/bin/env bash
# Rules in the auditors that gave a verdict without measuring the thing they name: an AIOS key
# the plugin does not have, a grep of functions.php for support declared in inc/ or in the parent
# theme, WP-CLI's own OPcache read as the site's, an object cache "found" on every site, an empty
# guard file reported as a backdoor. This pins what each rule reads now, and runs the scanner.
set -euo pipefail
cd "$(dirname "$0")/../.."
. tests/lib/assert.sh
gone() { [ "$(grep -Fc -- "$2" "$1" || true)" = 0 ] || fail "$1 is back to: $2 ($3)"; }

# --- keys AIOS has (read in its 5.5.1 source); it ignores an unknown one without a word ---
a=agents/wp-audit-aios.md
for k in aiowps_lockout_time_length aiowps_remove_wp_generator_meta_info aiowps_prevent_users_enumeration; do need_token $a "\`$k\`"; done
for k in aiowps_login_lockout_time_length aiowps_disable_wp_generator_meta aiowps_disable_users_enumeration; do gone $a "$k" "AIOS has no such key"; done
need_token $a 'UNKNOWN to this AIOS version'
need_token $a 'WP_PLUGIN_DIR' "the AIOS keys are looked for on the host, where a container's plugin is not"

# --- security ---
s=agents/wp-audit-security.md
need_token $s '\$wpdb->(query|get_results|get_row|get_var|get_col)\(' "SEC-002 looks at query() only, and a SELECT is injectable too"
need_token $s 'An escaper elsewhere on the line, around another value, is not a pass'
need_token $s '`define\(\s*' "SEC-005 misses a key passed to define()"
need_token $s '`WP_DEBUG` is `true` and `WP_DEBUG_DISPLAY` is not `false`' "SEC-009 is CRITICAL with debug off"
need_token $s 'scripts/php-in-uploads.php'
gone $s '`find wp-content/uploads -name "*.php"`' "empty guard files are not backdoors"

# --- performance ---
p=agents/wp-audit-performance.md
need_token $p 'Anything but `Default`' "PERF-038 passes a site with no object cache"
gone $p 'timer_stop' "it times the start of WP-CLI"
gone $p "opcache_get_status() ? 'ON'" "it reads the command line's OPcache"
need_token $p '%{time_starttransfer}'
need_token $p 'Never write a probe file into'
for c in PERF-019 PERF-025 PERF-026; do
  [ "$(grep -F "| $c@2 |" $p | grep -Fc 'parent theme')" = 1 ] || fail "$c looks at functions.php only"
done

# --- accessibility and practices: a child theme has no header.php, a block theme never does ---
y=agents/wp-audit-a11y.md; w=agents/wp-audit-practices.md
gone $y 'Grep header.php for `skip-link' "a child or block theme is a false CRITICAL"
gone $y 'Grep header.php for `language_attributes' "a child or block theme is a false CRITICAL"
need_token $y '### Read the page, not header.php'
need_token $y 'wp-block-template-skip-link' "a block theme before WordPress 7.0 adds its skip link from a script"
need_token $y 'Anything but a `200`' "an error page is judged as the site's"
need_token $y 'the child theme'"'"'s or else the parent'"'"'s'
need_token $w 'current_theme_supports($f)'
need_token $w '`N/A (block theme)` on one, where core prints `<title>`'

# --- GEO and SEO ---
g=agents/wp-audit-geo.md
need_token $g "function_exists('get_field') ? get_field('business_address','option')" "the site type probe is fatal without ACF"
need_token $g "'robots'    => trim(" "the head snapshot does not store robots"
need_token $g 'do not ask it for one' "GEO-A06 asks a noindexed page for a canonical"
r=skills/wp-audit-seo-standards/references
need_token $r/woocommerce-seo.md 'Helper::is_post_indexable(' "SEO-067 reads the post's own robots, not the effective ones"
need_token $r/woocommerce-seo.md 'noindex-tax-product_cat'
need_token $r/rankmath-sitemap-validation.md 'Helper::is_post_indexable('
gone $r/rankmath-sitemap-validation.md "post_type IN ('post','page')" "products and custom types are not checked"
need_token $r/rankmath-sitemap-validation.md "->filter = 'sample'" "a draft is looked for by its ?p= address, which no sitemap lists"
v=$r/rankmath-schema-validation.md
need_token $v 'renders no <meta name=description>' "zero descriptions read as OK"
need_token $v "'local_business_type'"
gone $v "=== 'localBusiness'" "Rank Math never stores that value"
for f in $v $r/audit-gotchas.md; do need_token $f 'array_unique(array(get_stylesheet_directory(), get_template_directory()))' "$f scans the parent theme only"; done

# --- the PHP and the shell inside those scripts parse ---
require_tool php
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir "$T/bin"; printf '#!/usr/bin/env bash\n[ "$1" = eval ] || exit 0\nprintf "<?php %%s" "$2" > "$OUT"\nphp -l "$OUT" >/dev/null\n' > "$T/bin/wp"; chmod +x "$T/bin/wp"
lint() { # lint <file> <text in the block>: run the block with a wp that only lints
  awk -v t="$2" '/^```bash/{f=1; b=""; next} /^```/{ if (f && index(b, t)) { print b; exit } f=0 } f { b = b $0 "\n" }' "$1" > "$T/block.sh"
  [ -s "$T/block.sh" ] || fail "$1 has no script holding: $2"
  out=$(OUT="$T/code.php" WP=wp PATH="$T/bin:$PATH" bash -e "$T/block.sh" 2>&1) || fail "the script of $1 holding '$2' does not parse: $out"
}
lint $v 'local_business_type'
lint $r/rankmath-sitemap-validation.md 'is_post_indexable'
lint $r/woocommerce-seo.md 'is_post_indexable'
lint $r/audit-gotchas.md 'CONFLICT: Theme JSON-LD'
lint $a 'WP_PLUGIN_DIR'
lint $g 'business_address'
lint $g 'og_image'
lint $w 'current_theme_supports'

# --- SEC-029's scanner: what runs, and what does not ---
u="$T/uploads"; mkdir -p "$u/2026"
: > "$u/index.php"
printf '<?php\n// Silence is golden.\n' > "$u/2026/index.php"
printf '<?php __halt_compiler();\n{"a":"system(1)"}' > "$u/settings.php"
printf '<?php exit; ?>\nlog line\n' > "$u/log.php"
printf '<?php\n// exit;\nexit( system( "id" ) );' > "$u/trick.php"
printf '\n  <?= `id` ?>' > "$u/short.phtml"
printf '<?php eval($_POST["x"]);' > "$u/2026/shell.PHP"
printf '<? system($_GET["c"]);' > "$u/tag.php"
printf '<?xml: system($_GET["c"]);' > "$u/label.php"
printf '<?xml version="1.0"?>\n<a/>' > "$u/feed.php"
printf 'not php <?php echo 1;' > "$u/readme.txt"
ln -s "$u" "$u/2026/loop"
out=$(php -d short_open_tag=0 skills/wp-cli-patterns/scripts/php-in-uploads.php "$u") || fail "the scanner exited $?"
[ "$(tail -n 1 <<<"$out")" = 'php-in-uploads: 5 executable, 5 inert' ] || fail "the scanner counted: $out"
for f in trick.php short.phtml shell.PHP tag.php label.php; do [ "$(grep -c "EXECUTABLE .*$f" <<<"$out")" = 1 ] || fail "the scanner missed $f: $out"; done
rc=0; php skills/wp-cli-patterns/scripts/php-in-uploads.php "$T/none" >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "an unreadable uploads exited $rc, want 2 (unmeasured)"

echo "PASS: auditors measure what their rules name"
