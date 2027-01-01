#!/usr/bin/env bash
# The GEO auditor's rendered-head snapshot samples products under a cap of their own. It runs the
# PHP of agents/wp-audit-geo.md with stubs, with and without a store.
set -euo pipefail
cd "$(dirname "$0")/../.."
# shellcheck source=tests/lib/assert.sh
source tests/lib/assert.sh

agent=agents/wp-audit-geo.md
need_token "$agent" 'nested in another node is not one' "GEO-A07 counts the seller of an Offer as an identity block"
require_tool php
php -r 'exit(class_exists("DOMDocument") ? 0 : 1);' || skip "php has no DOM extension"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
awk '/^### Procedure — rendered-head snapshot/{s=1} s && /^\$WP eval "$/{on=1; next} on && /^"$/{exit} on' "$agent" \
  | sed 's/\\\$/$/g; s/\\"/"/g' > "$tmp/body"
[ -s "$tmp/body" ] || fail "could not read the snapshot from $agent"
cat > "$tmp/s.php" <<'PHP'
<?php
// Newest first, as WordPress returns them: 60 products, then two pages. A query that mixes the
// types loses the pages to the cap.
function get_posts($a) {
	$all = array();
	for ($i = 160; $i > 100; $i--) { $all[] = (object) array('ID' => $i, 'post_type' => 'product'); }
	foreach (array(1, 2) as $i) { $all[] = (object) array('ID' => $i, 'post_type' => 'page'); }
	$all = array_filter($all, function ($p) use ($a) { return in_array($p->post_type, (array) $a['post_type'], true); });
	return array_slice(array_values($all), 0, $a['posts_per_page']);
}
function post_type_exists($t) { return 'product' === $t && '1' === getenv('STORE'); }
function get_permalink($id) { return "http://x.test/$id/"; }
function wp_remote_get($u) { return '<html lang="es"><head><meta property="og:type" content="T"></head><body><h1>H</h1></body></html>'; }
function wp_remote_retrieve_body($r) { return $r; }
function wp_json_encode($v) { return json_encode($v); }
PHP
cat "$tmp/body" >> "$tmp/s.php"

snapshot() { # <1 for a store, 0 for no store>: how many entries of each type carry a parsed head
  STORE=$1 php "$tmp/s.php" > "$tmp/s.json"
  php -r '
$n = array("page" => 0, "product" => 0);
foreach (json_decode(file_get_contents($argv[1]), true) as $e) { $n[$e["type"]] += "es" === $e["html_lang"] && "T" === $e["og_type"] && 1 === $e["h1_count"] ? 1 : 0; }
echo "pages ", $n["page"], ", products ", $n["product"];' "$tmp/s.json"
}
got=$(snapshot 0)
[ "$got" = "pages 2, products 0" ] || fail "the snapshot with no store: expected pages 2, products 0, got $got"
got=$(snapshot 1)
[ "$got" = "pages 2, products 20" ] || fail "the snapshot of a store: expected pages 2, products 20, got $got"

echo "PASS: the GEO snapshot samples products without losing the pages"
