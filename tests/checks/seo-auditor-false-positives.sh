#!/usr/bin/env bash
# A read-only run of the SEO auditor on a real bilingual store reported defects the site did
# not have. SEO-032 read three Rank Math options that do not exist, and the configurator wrote
# the same three, so its fix changed nothing and the finding never closed. SEO-027/028 looked
# for a file WordPress serves without one. The rendered-head snapshot followed redirects and
# stored the cart's head under the checkout's URL. SEO-048 counted words with an ASCII function.
#
# The commands are extracted from the markdown and run against stubs, not only grepped.
set -euo pipefail
cd "$(dirname "$0")/../.."
. tests/lib/assert.sh

agent=agents/wp-audit-seo.md
rankmath=agents/wp-audit-rankmath.md
script=skills/wp-audit-seo-standards/scripts/rankmath-archive-robots.php
head=skills/wp-audit-seo-standards/references/seo-procedures-rendered-head.md
content=skills/wp-audit-seo-standards/references/seo-procedures-content-and-links.md

row() { grep -E "^\| $1 \|" "$agent" || fail "$agent has no $1 row"; }
in_row() { [ "$(row "$1" | grep -Fc -- "$2")" -gt 0 ] || fail "$3"; }
not_in_row() { [ "$(row "$1" | grep -Fc -- "$2" || true)" -eq 0 ] || fail "$3"; }

# --- wording -----------------------------------------------------------------------------
for k in noindex_tax_post_tag noindex_date_archive noindex_author_archive; do
  not_in_row SEO-032 "$k" "SEO-032 reads $k, which Rank Math does not have"
done
in_row SEO-032 'scripts/rankmath-archive-robots.php' "SEO-032 does not run the archive script"
for id in SEO-027 SEO-028; do
  not_in_row "$id" file_exists "$id looks for a file; the answer is served without one"
  in_row "$id" 'Served text files' "$id does not point to the served-answer command"
done
in_row SEO-074 'wc_get_product_terms' "SEO-074 misses the WooCommerce term getter"
in_row SEO-012 'SEO-039' "SEO-012 no longer warns that theme JSON-LD creates SEO-039"
not_in_row SEO-048 str_word_count "SEO-048 counts words with an ASCII function"
need_token "$agent" 'Read *Applicability Gate* in' "the local gate is not read before it is decided"
for id in SEO-027 SEO-026 SEO-012 SEO-051; do
  [ "$(sed -n '/^## Step 3/,/^## Step 4/p' "$agent" | grep -Fc "($id)")" -gt 0 ] || fail "a live check has no id ($id)"
done
need_token "$head" 'local copy is noindexed' "SEO-038 reports every page of a noindexed copy"
need_token "$head" 'is never the finding' "SEO-040 reads url_to_postid() 0 as a broken target"
need_token "$head" '`is_front`, puts the brand first' "SEO-052 reads the front-page tagline as the brand"
need_token "$content" '`str_word_count()` is ASCII' "SEO-048 lost its reason"

need_token "$agent" 'resource `option:blog_public`' "a production site hidden by blog_public is not a finding"

# Every UNMEASURED reason these files dictate must be one the coverage gate accepts; any other
# wording is counted as a check not run and sent back to be measured again.
require_tool node
reasons=$(tr '\n' ' ' < "$head" | tr -s ' ' | grep -oE '`UNMEASURED` \("[^"]+"\)' | sed 's/.*("//; s/")$//') || fail "$head dictates no UNMEASURED reason"
[ "$(grep -c . <<<"$reasons")" -ge 3 ] || fail "expected the SEO-038, SEO-069 and no-200 reasons in $head, got: $reasons"
while IFS= read -r r; do
  node --input-type=module -e "
    import { classifyUnmeasured } from '$PWD/bin/lib/audit-schema.mjs';
    process.exit(classifyUnmeasured(process.argv[1]) ? 0 : 1);" "$r" || fail "the coverage gate rejects the reason: $r"
done <<<"$reasons"

# --- behavior ----------------------------------------------------------------------------
require_tool php
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

# archives PHP-ARRAY: run the SEO-032 script over those stored options.
archives() {
  printf '<?php function get_option($n, $d = false) { return %s; } require %s;' "$1" "'$PWD/$script'" > "$tmp/a.php"
  php "$tmp/a.php"
}
expect() { [ "$1" = "$2" ] || fail "$3: expected
$2
got
$1"; }

expect "$(archives "array('tax_post_tag_custom_robots'=>'on','tax_post_tag_robots'=>array('noindex'),'disable_date_archives'=>'on','disable_author_archives'=>'on')")" \
"post_tag: noindexed (tax_post_tag_robots)
date: disabled (disable_date_archives)
author: disabled (disable_author_archives)" "a closed site"
# The switch is off, so the stored list is ignored; '1' is not true for the author redirect.
expect "$(archives "array('tax_post_tag_custom_robots'=>'off','tax_post_tag_robots'=>array('noindex'),'date_archive_robots'=>array('index'),'disable_author_archives'=>'1')")" \
"post_tag: INDEXABLE (robots_global)
date: INDEXABLE (date_archive_robots)
author: INDEXABLE (robots_global)" "an open site"

# What the configurator writes must satisfy the check that asked for it.
block=$(sed -n '/^\/\/ Noindex rules for archives/,/^unset(/p' "$rankmath" | sed 's/\\\$/$/g')
[ -n "$block" ] || fail "$rankmath has no archive block"
printf '<?php $opts = array("noindex_date_archive" => "on"); %s\necho var_export($opts, true);' "$block" > "$tmp/w.php"
written=$(php "$tmp/w.php")
[ "$(grep -c noindex_date_archive <<<"$written" || true)" -eq 0 ] || fail "$rankmath keeps the dead option"
[ "$(archives "$written" | grep -c INDEXABLE || true)" -eq 0 ] || fail "$rankmath leaves an archive indexable: $(archives "$written")"

kept=$(sed 's/"noindex_date_archive" => "on"/"tax_post_tag_robots" => array("index"), "author_robots" => array("index")/' "$tmp/w.php" > "$tmp/k.php"; php "$tmp/k.php")
expect "$(archives "$kept")" \
"post_tag: INDEXABLE (robots_global)
date: noindexed (date_archive_robots)
author: INDEXABLE (robots_global)" "the configurator on a site whose owner chose index"

# An approved fix does overwrite the stored choice, and leaves robots_global alone.
awk '/^## Step 4\.1:/{s=1} s && /^\$WP eval "$/{on=1; next} on && /^"$/{exit} on' "$rankmath" | sed 's/\\\$/$/g' > "$tmp/fix"
[ -s "$tmp/fix" ] || fail "$rankmath Step 4.1 has no SEO-032 fix command"
{ printf '%s\n' '<?php function get_option($n, $d = false) { return array("robots_global" => array("index"), "tax_post_tag_custom_robots" => "off", "tax_post_tag_robots" => array("noindex"), "date_archive_robots" => array("index"), "author_robots" => array("index")); }' \
  'function update_option($n, $v) { var_export($v); }'; cat "$tmp/fix"; } > "$tmp/f.php"
fixed=$(php "$tmp/f.php")
expect "$(archives "$fixed")" \
"post_tag: noindexed (tax_post_tag_robots)
date: noindexed (date_archive_robots)
author: noindexed (author_robots)" "the approved SEO-032 fix"
[ "$(tr -d ' \n' <<<"$fixed" | grep -Fc "'robots_global'=>array(0=>'index',)")" -eq 1 ] || fail "the SEO-032 fix changed robots_global"

# Words, with the pattern of the row itself. The shell turns \\$ into $ before PHP sees it.
pattern=$(row SEO-048 | grep -oE "'/\[.*/u'") || fail "SEO-048 has no word pattern"
printf '<?php echo preg_match_all(%s, "Categoría, diseño español: l\\u{2019}été 2026 — año-luz cafe\\u{301}s");' "$pattern" > "$tmp/c.php"
expect "$(php "$tmp/c.php")" 7 "SEO-048 word count"

# The snapshot, run with stubs: a redirect is recorded, never stored as that page's head.
php -r 'exit(class_exists("DOMDocument") ? 0 : 1);' || skip "php has no DOM extension"
awk '/^\$WP eval "$/{on=1; next} on && /^"$/{exit} on' "$head" | sed 's/\\\$/$/g; s/\\"/"/g' > "$tmp/body"
[ -s "$tmp/body" ] || fail "could not read the snapshot from $head"
cat > "$tmp/s.php" <<'PHP'
<?php
// Newest first, as WordPress returns them: 60 products, then the three pages. A query that mixes
// the types loses the pages to the cap.
function get_posts($a) {
	$all = array();
	for ($i = 160; $i > 100; $i--) { $all[] = (object) array('ID' => $i, 'post_type' => 'product'); }
	foreach (array(1, 2, 3) as $i) { $all[] = (object) array('ID' => $i, 'post_type' => 'page'); }
	$all = array_filter($all, function ($p) use ($a) { return in_array($p->post_type, (array) $a['post_type'], true); });
	return array_slice(array_values($all), 0, $a['posts_per_page']);
}
function post_type_exists($t) { return 'product' === $t && '1' === getenv('STORE'); }
function get_permalink($id) { return "http://x.test/$id/"; }
function get_option($n, $d = false) { return 'page_on_front' === $n ? '1' : $d; }
function pll_get_post_translations($id) { return array('es' => 1, 'en' => 3); }
function wp_remote_get($u, $a = array()) {
	$moved = 'http://x.test/2/' === $u;
	if ($moved && !(isset($a['redirection']) && 0 === $a['redirection'])) { $moved = false; }
	return $moved ? array(302, '', 'http://x.test/cart/') : array(200, '<html lang="es"><head><meta name="robots" content="NOINDEX"><meta property="og:title" content="O"><meta property="og:url" content="U"><title>T</title></head></html>', '');
}
function wp_remote_retrieve_response_code($r) { return $r[0]; }
function wp_remote_retrieve_body($r) { return $r[1]; }
function wp_remote_retrieve_header($r, $h) { return $r[2]; }
function wp_json_encode($v) { return json_encode($v); }
PHP
cat "$tmp/body" >> "$tmp/s.php"
printf '\n' >> "$tmp/s.php"
snapshot() { # <1 for a store, 0 for no store>
  STORE=$1 php "$tmp/s.php" > "$tmp/s.json"
  php -r '
$products = 0;
foreach (json_decode(file_get_contents($argv[1]), true) as $e) {
	if ("product" === $e["type"]) { $products += isset($e["title"]) ? 1 : 0; continue; }
	echo $e["id"], " ", $e["type"], " ", $e["status"], " ", isset($e["title"]) ? $e["robots"] . " " . $e["og_title"] . $e["og_url"] . " " . ($e["is_front"] ? "front" : "inner") : $e["location"], "\n";
}
echo "products: ", $products, "\n";' "$tmp/s.json"
}
pages="1 page 200 noindex OU front
2 page 302 http://x.test/cart/
3 page 200 noindex OU front"
expect "$(snapshot 0)" "$pages
products: 0" "the rendered-head snapshot with no store"
# Products have their own cap, so a large catalogue does not push the pages out of the sample.
expect "$(snapshot 1)" "$pages
products: 20" "the rendered-head snapshot of a store"
need_token "$head" 'Every product is like that when Polylang does not translate the `product` post type' "a product with no Polylang language reads as a locale mismatch"
need_token "$head" 'report a product with no language as SEO-045' "a product with no language is reported by no check"

echo "PASS: the SEO auditor measures what Rank Math and the server answer"
