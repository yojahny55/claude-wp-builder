<?php
/**
 * A new counterpart keeps its source's date, sticky state and terms inside a real WordPress
 * with real Polylang. The unit check stubs get_object_taxonomies(), which is exactly what hid
 * a defect: the real list includes Polylang's own "language" and "post_translations"
 * taxonomies, and copying them sends the counterpart back to the source language.
 */
require_once dirname( __DIR__, 3 ) . '/skills/wp-polylang/scripts/pll-lib.php';

$GLOBALS['pllx_fixture_failed'] = 0;
function t( $label, $got, $want ) {
	if ( $got !== $want ) {
		echo "FAIL [$label]\n  got:  " . var_export( $got, true ) . "\n  want: " . var_export( $want, true ) . "\n";
		$GLOBALS['pllx_fixture_failed'] = 1;
		return false;
	}
	echo "ok   [$label]\n";
	return true;
}

if ( ! function_exists( 'PLL' ) ) {
	echo "FAIL [setup] Polylang is not loaded\n";
	exit( 1 );
}
$have = (array) pll_languages_list();
foreach ( array( 'en' => 'en_US', 'es' => 'es_ES' ) as $code => $locale ) {
	if ( ! in_array( $code, $have, true ) ) {
		pllx_add_language( $code, array( $code => $locale ) );
	}
}

$src_cat = wp_insert_term( 'Fixture news', 'category' );
$dst_cat = wp_insert_term( 'Fixture news en', 'category' );
pll_set_term_language( $src_cat['term_id'], 'es' );
pll_set_term_language( $dst_cat['term_id'], 'en' );
pll_save_term_translations( array( 'es' => $src_cat['term_id'], 'en' => $dst_cat['term_id'] ) );

$src = wp_insert_post( array( 'post_title' => 'Fixture source', 'post_status' => 'publish', 'post_date' => '2023-02-03 04:05:06', 'post_category' => array( $src_cat['term_id'] ) ) );
pll_set_post_language( $src, 'es' );
stick_post( $src );

// What pll-import.php does for a new counterpart.
$source_post = get_post( $src );
$arr         = pllx_counterpart_dates( array( 'post_title' => 'Fixture target', 'post_status' => 'publish', 'post_type' => 'post' ), $source_post );
$dst         = wp_insert_post( $arr );
pll_set_post_language( $dst, 'en' );
pll_save_post_translations( array( 'es' => $src, 'en' => $dst ) );
pllx_copy_sticky( $src, $dst );
pllx_copy_post_terms( $src, $dst, 'en' );

t( 'language stays en', pll_get_post_language( $dst ), 'en' );
$group = pll_get_post_translations( $dst );
ksort( $group );
t( 'group intact', $group, array( 'en' => $dst, 'es' => $src ) );
t( 'date', get_post( $dst )->post_date, '2023-02-03 04:05:06' );
t( 'sticky', is_sticky( $dst ), true );
t( 'translated category', wp_get_object_terms( $dst, 'category', array( 'fields' => 'ids' ) ), array( (int) $dst_cat['term_id'] ) );

if ( $GLOBALS['pllx_fixture_failed'] ) {
	exit( 1 );
}
echo "INTEGRATION OK\n";
