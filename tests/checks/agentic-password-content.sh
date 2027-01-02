#!/usr/bin/env bash
# A page with a password is `publish`, so the agentic surfaces put it in llms.txt, its whole text
# in llms-full.txt, and its FAQ in the page's own JSON-LD, all without the password. This runs the
# template's real builders over stub data: one open and one protected entry of each kind.
set -euo pipefail
cd "$(dirname "$0")/../.."
. tests/lib/assert.sh
require_tool php

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
sed -e 's/__prefix__/demo/g' -e 's/__SITE_TYPE__/merchant/g' templates/agentic/agentic.php > "$tmp/agentic.php"
cat > "$tmp/run.php" <<'PHP'
<?php
define( 'ABSPATH', '/' );
class WP_Post { public $ID, $post_type, $post_title, $post_password, $post_content, $post_excerpt = '', $post_status = 'publish', $post_name;
	function __construct( $id, $type, $title, $pass, $text ) { $this->ID = $id; $this->post_type = $type; $this->post_title = $title; $this->post_password = $pass; $this->post_content = $text; $this->post_name = strtolower( $title ); } }
$faq = '<details><summary>Q</summary><p>%s</p></details>';
$GLOBALS['all'] = array(
	new WP_Post( 1, 'page', 'Openpage', '', sprintf( $faq, 'open text' ) ), new WP_Post( 2, 'page', 'Lockedpage', 'x', sprintf( $faq, 'SECRET page' ) ),
	new WP_Post( 3, 'post', 'Openpost', '', 'open text' ), new WP_Post( 4, 'post', 'Lockedpost', 'x', 'SECRET post' ),
	new WP_Post( 5, 'product', 'Openproduct', '', '' ), new WP_Post( 6, 'product', 'Lockedproduct', 'x', '' ),
);
$GLOBALS['hooks'] = array(); $GLOBALS['status'] = 200; $GLOBALS['current'] = null;
function add_action( $h, $f, $p = 10 ) { $GLOBALS['hooks'][ $h ][] = $f; }
function add_filter( $h, $f, $p = 10 ) {}
function byid( $id ) { foreach ( $GLOBALS['all'] as $p ) { if ( $p->ID === $id ) { return $p; } } return null; }
function get_posts( $a ) { return array_filter( $GLOBALS['all'], function ( $p ) use ( $a ) {
	return in_array( $p->post_type, (array) $a['post_type'], true ) && ( ! isset( $a['has_password'] ) || $a['has_password'] === ( '' !== $p->post_password ) ); } ); }
function get_pages( $a ) { return get_posts( array( 'post_type' => 'page' ) ); }
function get_page_by_path( $s ) { foreach ( $GLOBALS['all'] as $p ) { if ( $p->post_name === $s ) { return $p; } } return null; }
function get_post_field( $f, $id ) { return byid( $id )->$f; }
function post_password_required( $p ) { return '' !== $p->post_password; }
class P { public $id; function __construct( $id ) { $this->id = $id; } function get_id() { return $this->id; } function get_name() { return byid( $this->id )->post_title; } function get_price() { return '9'; } }
function wc_get_products( $a ) { return array( new P( 5 ), new P( 6 ) ); }
function get_woocommerce_currency() { return 'EUR'; }
function get_bloginfo( $k ) { return 'Demo'; }
function home_url( $p = '/' ) { return 'https://demo.test' . $p; }
function get_permalink( $p ) { return 'https://demo.test/?p=' . ( is_object( $p ) ? $p->ID : $p ); }
function get_the_title( $p ) { return 'T'; }
function get_post_ancestors( $p ) { return array(); }
function wp_strip_all_tags( $s ) { return strip_tags( $s ); }
function wp_trim_words( $s, $n, $m ) { return strip_tags( $s ); } // WordPress strips tags here too
function sanitize_title( $s ) { return strtolower( $s ); }
function status_header( $c ) { $GLOBALS['status'] = $c; }
function wp_json_encode( $d, $f = 0 ) { return json_encode( $d, $f ); }
function __( $s, $d = '' ) { return 'Home' === $s ? 'Inicio' : $s; }
function get_theme_mod( $k ) { return ''; }
function get_option( $k, $f = '' ) { return $f; }
function is_singular() { return true; }
function get_queried_object() { return $GLOBALS['current']; }
require $argv[1];
function head( $id ) { $GLOBALS['current'] = byid( $id ); ob_start(); foreach ( $GLOBALS['hooks']['wp_head'] as $f ) { $f(); } return ob_get_clean(); }
$out = array(
	'llms.txt'             => array( demo_llms_txt(), 'Openpage' ),
	'llms.txt posts'       => array( demo_llms_txt(), 'Openpost' ),
	'llms-full.txt'        => array( demo_llms_full_txt(), 'Openpost' ),
	'pricing.md'           => array( demo_pricing_md(), 'Openproduct' ),
	'the area of a parent' => array( demo_area_llms_txt( 'openpage' ), 'Openpage' ),
	'FAQ JSON-LD'          => array( head( 1 ) . '|', 'open text' ),
	'FAQ JSON-LD locked'   => array( head( 2 ), 'BreadcrumbList' ),
);
foreach ( $out as $name => $row ) {
	if ( false === strpos( $row[0], $row[1] ) ) { echo "$name lost the open content\n"; exit( 1 ); }
	if ( preg_match( '/SECRET|Locked/', $row[0] ) ) { echo "$name publishes content that has a password\n"; exit( 1 ); }
}
$GLOBALS['all'][2]->post_content = 'Ships in &lt;5 days &amp; free';
if ( false === strpos( demo_llms_txt(), 'Ships in <5 days & free' ) ) { echo "the excerpt loses text written with entities\n"; exit( 1 ); }
$area = demo_area_llms_txt( 'lockedpage' );
if ( 404 !== $GLOBALS['status'] || preg_match( '/SECRET|Locked/', $area ) ) { echo "the area file of a page with a password is not a 404\n"; exit( 1 ); }
PHP
out=$(php "$tmp/run.php" "$tmp/agentic.php" 2>&1) || fail "$out"
[ -z "$out" ] || fail "the stub run printed: $out"
echo "PASS: agentic surfaces leave out every entry that has a password"
