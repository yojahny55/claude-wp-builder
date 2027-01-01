<?php
/**
 * SEO-032 with Rank Math: which archives stay indexable. Read-only.
 *
 *   $WP eval-file ${CLAUDE_PLUGIN_ROOT}/skills/wp-audit-seo-standards/scripts/rankmath-archive-robots.php
 *
 * Prints one line per archive type: `<type>: noindexed|disabled|INDEXABLE (<option that decides>)`.
 *
 * The values are read the way Rank Math reads them. 'on' and 'true' become true, and the author
 * redirect compares with `true ===`, so a stored '1' does not disable author archives.
 */

$wpb_opts = (array) get_option( 'rank-math-options-titles', array() );

$wpb_value = function ( $key ) use ( $wpb_opts ) {
	$value = isset( $wpb_opts[ $key ] ) ? $wpb_opts[ $key ] : null;
	if ( 'on' === $value || 'true' === $value ) {
		return true;
	}
	if ( 'off' === $value || 'false' === $value || '0' === $value ) {
		return false;
	}
	return $value;
};

$wpb_noindex = function ( $key ) use ( $wpb_value ) {
	return in_array( 'noindex', (array) $wpb_value( $key ), true );
};

// Own robots count only while the custom switch is on; otherwise the global ones apply.
$wpb_archive = function ( $prefix ) use ( $wpb_value, $wpb_noindex ) {
	$key = $wpb_value( $prefix . '_custom_robots' ) ? $prefix . '_robots' : 'robots_global';
	return ( $wpb_noindex( $key ) ? 'noindexed' : 'INDEXABLE' ) . ' (' . $key . ')';
};

echo 'post_tag: ' . $wpb_archive( 'tax_post_tag' ) . PHP_EOL;

if ( $wpb_value( 'disable_date_archives' ) ) {
	echo 'date: disabled (disable_date_archives)' . PHP_EOL;
} else {
	$wpb_key = $wpb_value( 'date_archive_robots' ) ? 'date_archive_robots' : 'robots_global';
	echo 'date: ' . ( $wpb_noindex( $wpb_key ) ? 'noindexed' : 'INDEXABLE' ) . ' (' . $wpb_key . ')' . PHP_EOL;
}

if ( true === $wpb_value( 'disable_author_archives' ) ) {
	echo 'author: disabled (disable_author_archives)' . PHP_EOL;
} else {
	echo 'author: ' . $wpb_archive( 'author' ) . PHP_EOL;
}
