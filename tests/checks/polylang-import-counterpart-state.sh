#!/usr/bin/env bash
# pll-import.php created a new counterpart with wp_insert_post() and copied only the
# author. The translation therefore got its creation moment as post_date (listings in the
# second language ordered and dated differently), was not sticky when its source was, and
# sat in the default category while a translated custom post type had no term at all.
# The helpers live in pll-lib.php and are run here against stubbed WordPress functions;
# the call sites in pll-import.php and the seed recipe are grepped.
set -euo pipefail
. "$(dirname "$0")/../lib/assert.sh"
require_tool php
cd "$(dirname "$0")/../.."

lib=skills/wp-polylang/scripts/pll-lib.php
imp=skills/wp-polylang/scripts/pll-import.php
rec=skills/wp-seed-run/references/bilingual.md

out=$(php -d error_reporting=E_ALL -d display_errors=1 -r '
require_once "'"$PWD/$lib"'";
$fail = 0;
function check( $label, $got, $want ) {
    global $fail;
    if ( $got !== $want ) { echo "MISMATCH [$label] got: " . var_export( $got, true ) . " want: " . var_export( $want, true ) . "\n"; $fail = 1; }
}
class WP_Error {}
$GLOBALS["sticky"] = array( 10 );
$GLOBALS["terms"]  = array( 10 => array( "category" => array( 3, 4 ), "kind" => array( 7 ), "post_tag" => array( 9 ), "post_format" => array( 5 ), "language" => array( 1 ), "post_translations" => array( 2 ) ) );
$GLOBALS["set"]    = array();
function is_wp_error( $x ) { return $x instanceof WP_Error; }
function is_sticky( $id ) { return in_array( $id, $GLOBALS["sticky"], true ); }
function stick_post( $id ) { $GLOBALS["sticky"][] = $id; }
function get_post_type( $id ) { return "post"; }
function get_object_taxonomies( $t ) { return array( "category", "kind", "post_tag", "post_format", "language", "post_translations" ); }
function get_taxonomy( $t ) { return (object) ( in_array( $t, array( "language", "post_translations" ), true ) ? array( "_pll" => true ) : array() ); }
function wp_get_object_terms( $id, $tax, $a ) { return isset( $GLOBALS["terms"][ $id ][ $tax ] ) ? $GLOBALS["terms"][ $id ][ $tax ] : array(); }
function pll_is_translated_taxonomy( $tax ) { return ! in_array( $tax, array( "post_tag", "post_format", "language", "post_translations" ), true ); }
function pll_get_term( $id, $lang ) { $m = array( 3 => 30, 7 => 70 ); return "en" === $lang && isset( $m[ $id ] ) ? $m[ $id ] : 0; }
function wp_set_object_terms( $id, $ids, $tax ) { $GLOBALS["set"][ $id ][ $tax ] = $ids; }

$src = (object) array( "post_date" => "2024-03-05 10:20:30", "post_date_gmt" => "2024-03-05 09:20:30" );
$arr = pllx_counterpart_dates( array( "post_title" => "T" ), $src );
check( "post_date", $arr["post_date"], "2024-03-05 10:20:30" );
check( "post_date_gmt", $arr["post_date_gmt"], "2024-03-05 09:20:30" );
check( "keeps fields", $arr["post_title"], "T" );

check( "sticky copied", pllx_copy_sticky( 10, 20 ) && is_sticky( 20 ), true );
check( "not sticky stays", pllx_copy_sticky( 11, 21 ) || is_sticky( 21 ), false );

$missing = pllx_copy_post_terms( 10, 20, "en" );
check( "translated taxonomy mapped", $GLOBALS["set"][20]["category"], array( 30 ) );
check( "cpt taxonomy mapped", $GLOBALS["set"][20]["kind"], array( 70 ) );
check( "untranslated taxonomy same term", $GLOBALS["set"][20]["post_tag"], array( 9 ) );
check( "post_format copied untranslated", $GLOBALS["set"][20]["post_format"], array( 5 ) );
check( "language taxonomy skipped", isset( $GLOBALS["set"][20]["language"] ), false );
check( "group taxonomy skipped", isset( $GLOBALS["set"][20]["post_translations"] ), false );
check( "unmapped counted", $missing, 1 );
$GLOBALS["set"] = array();
$GLOBALS["terms"][12] = array( "category" => array( 4 ) );
pllx_copy_post_terms( 12, 22, "en" );
check( "nothing mapped leaves taxonomy alone", $GLOBALS["set"], array() );
exit( $fail );
' 2>&1) || fail "behaviour:"$'\n'"$out"

grep -qF 'pllx_counterpart_dates(' "$imp" || fail "$imp does not give a new counterpart its source's dates"
grep -qF 'pllx_copy_sticky(' "$imp" || fail "$imp does not copy the sticky state"
grep -qF 'pllx_copy_post_terms(' "$imp" || fail "$imp does not map the terms of new counterparts"
# Only for new counterparts: all three sit under $is_new_post / the new-insert branch.
grep -qE 'if \( \$is_new_post \) \{' "$imp" || fail "$imp applies sticky/terms without the new-counterpart guard"
grep -qF -- '--post_date=' "$rec" && grep -qF 'stick_post' "$rec" && grep -qF 'post term set' "$rec" \
  || fail "$rec does not carry date, sticky and terms for a counterpart"
grep -qF 'except Polylang'"'"'s own (`language`, `post_translations`' "$rec" \
  || fail "$rec does not exclude Polylang's own taxonomies from the term copy"
echo PASS
