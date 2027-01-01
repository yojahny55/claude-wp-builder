#!/usr/bin/env bash
# The GEO auditor's rendered-head snapshot samples every public post type, each under its own cap, and
# never stores a redirect as a head. It runs the PHP of agents/wp-audit-geo.md with stubs.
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
// What the site registers: viewable or not, in search or not, translated by Polylang or not.
function registered() {
	$t = array('post' => array(1, 1, 1), 'page' => array(1, 1, 1), 'attachment' => array(1, 1, 1));
	if ('1' === getenv('STORE')) { $t += array('product' => array(1, 1, 1), 'service' => array(1, 1, 1), 'job' => array(1, 1, 0), 'quote' => array(0, 1, 1), 'builder_template' => array(1, 0, 1)); }
	return $t;
}
function get_post_types($a = array()) {
	$all = array_filter(registered(), function ($f) use ($a) { return !isset($a['exclude_from_search']) || $a['exclude_from_search'] !== (bool) $f[1]; });
	return array_combine(array_keys($all), array_keys($all));
}
function is_post_type_viewable($t) { return (bool) registered()[$t][0]; }
// Newest first, as WordPress returns them: 60 of each other type, then the pages. A query that
// mixes the types loses the pages to the cap.
function get_posts($a) {
	$all = array();
	foreach (array('product', 'service', 'job', 'quote', 'builder_template', 'attachment') as $n => $t) {
		for ($i = 160; $i > 100; $i--) { $all[] = (object) array('ID' => 1000 * $n + $i, 'post_type' => $t); }
	}
	foreach (array(1, 2, 3) as $i) { $all[] = (object) array('ID' => $i, 'post_type' => 'page'); }
	$all = array_filter($all, function ($p) use ($a) { return in_array($p->post_type, (array) $a['post_type'], true); });
	return array_slice(array_values($all), 0, $a['posts_per_page']);
}
function get_permalink($id) { return "http://x.test/$id/"; }
function wp_remote_get($u, $a = array()) {
	$moved = 'http://x.test/2/' === $u && isset($a['redirection']) && 0 === $a['redirection'];
	return $moved ? array(302, '', 'http://x.test/cart/') : array(200, '<html lang="es"><head><meta property="og:type" content="T"></head><body><h1>H</h1></body></html>', '');
}
function wp_remote_retrieve_response_code($r) { return $r[0]; }
function wp_remote_retrieve_body($r) { return $r[1]; }
function wp_remote_retrieve_header($r, $h) { return $r[2]; }
function wp_json_encode($v) { return json_encode($v); }
PHP
cat "$tmp/body" >> "$tmp/s.php"

snapshot() { # <1 for a store, 0 for a site with no types of its own>: parsed heads per type
  STORE=$1 php "$tmp/s.php" > "$tmp/s.json"
  php -r '
$n = array("moved" => 0);
foreach (json_decode(file_get_contents($argv[1]), true) as $e) {
	if (200 !== $e["status"]) { $n["moved"] += "http://x.test/cart/" === $e["location"] && !isset($e["html_lang"]) ? 1 : 0; continue; }
	$n[$e["type"]] = (isset($n[$e["type"]]) ? $n[$e["type"]] : 0) + ("es" === $e["html_lang"] && "T" === $e["og_type"] && 1 === $e["h1_count"] ? 1 : 0);
}
echo json_encode($n);' "$tmp/s.json"
}
# A redirect is recorded, never stored as the head of that page.
got=$(snapshot 0)
want='{"moved":1,"page":2}'
[ "$got" = "$want" ] || fail "the snapshot of a site with no types of its own: expected $want, got $got"
# A type with no single page, a page-builder template and an attachment are not sampled.
got=$(snapshot 1)
want='{"moved":1,"page":2,"product":10,"service":10,"job":10}'
[ "$got" = "$want" ] || fail "the snapshot of a store: expected $want, got $got"

echo "PASS: the GEO snapshot samples every public type without losing the pages"
