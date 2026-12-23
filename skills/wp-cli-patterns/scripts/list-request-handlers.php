<?php
/**
 * List the request handlers a site really registers, with who can call each one.
 *
 * Usage: wp --exec='define("WP_ADMIN",true);define("DOING_AJAX",true);' \
 *          eval-file list-request-handlers.php [<path from the site root>...]
 *
 * Read-only: it reads the hook table and the place each callback is declared. It calls no handler.
 * Prints one JSON object:
 *
 *   handlers  one row per hook: `hook`, `access` and `callbacks` in the order they run. `access` is
 *             `anonymous` (no session needed) or `signed-in` (any account, a customer included).
 *             Each callback has `priority`, `callback` and `file` (`path:line` from the site root,
 *             null for a PHP built-in)
 *   count     how many rows
 *
 * With paths, a hook is listed when at least one of its callbacks is declared under one of them.
 * All its callbacks are printed: one that runs first from other code is often a guard.
 *
 * It does not see REST routes, a handler registered on `admin_init` or later (plugins write there,
 * so this script does not fire it), nor the `woocommerce_api_*` callback of a payment gateway, which
 * exists only once WooCommerce builds its gateways. It does not build them: a gateway's constructor
 * can call the payment provider.
 *
 * WHY THIS EXISTS. A grep for `wp_ajax_` finds handlers in modules that are switched off and says
 * nothing about a guard added elsewhere. WP-CLI alone misses the ones that matter: plugins load
 * their settings screens behind is_admin(), which is true for every admin-ajax.php request, a
 * customer's too, and false in WP-CLI. Hence the two constants, which must be defined before
 * WordPress loads.
 */

if ( ! defined( 'ABSPATH' ) ) {
	exit( 1 );
}
if ( ! is_admin() || ! wp_doing_ajax() ) {
	fwrite( STDERR, "list-request-handlers: run it with wp --exec='define(\"WP_ADMIN\",true);define(\"DOING_AJAX\",true);', or the handlers behind is_admin() are missing\n" );
	exit( 1 );
}

$cwb_root  = str_replace( '\\', '/', (string) realpath( ABSPATH ) ) . '/';
$cwb_paths = array();
foreach ( isset( $args ) ? (array) $args : array() as $cwb_path ) {
	$cwb_real = realpath( '/' === substr( $cwb_path, 0, 1 ) ? $cwb_path : ABSPATH . $cwb_path );
	if ( false === $cwb_real ) {
		fwrite( STDERR, "list-request-handlers: no such path: {$cwb_path}\n" );
		exit( 1 );
	}
	$cwb_paths[] = $cwb_real;
}

$cwb_describe = static function ( $callback ) {
	try {
		if ( is_string( $callback ) && false !== strpos( $callback, '::' ) ) {
			$callback = explode( '::', $callback, 2 );
		}
		if ( is_array( $callback ) ) {
			$name = ( is_object( $callback[0] ) ? get_class( $callback[0] ) : $callback[0] ) . '::' . $callback[1];
			// A method served by __call() has no declaration of its own: name the class instead.
			$ref = method_exists( $callback[0], $callback[1] ) ? new ReflectionMethod( $callback[0], $callback[1] ) : new ReflectionClass( $callback[0] );
		} elseif ( $callback instanceof Closure ) {
			$name = 'closure';
			$ref  = new ReflectionFunction( $callback );
		} elseif ( is_object( $callback ) ) {
			$name = get_class( $callback ) . '::__invoke';
			$ref  = new ReflectionMethod( $callback, '__invoke' );
		} else {
			$name = (string) $callback;
			$ref  = new ReflectionFunction( $callback );
		}
	} catch ( ReflectionException $e ) {
		$ref = null;
	}
	return array( $name, $ref && $ref->getFileName() ? $ref->getFileName() : null, $ref ? (int) $ref->getStartLine() : 0 );
};

$cwb_rows = array();
foreach ( $GLOBALS['wp_filter'] as $cwb_hook => $cwb_entry ) {
	if ( ! preg_match( '/^(wp_ajax_|wc_ajax_|admin_post_|woocommerce_api_)./', (string) $cwb_hook ) ) {
		continue;
	}
	$cwb_callbacks = array();
	$cwb_inside    = ! $cwb_paths;
	$cwb_by_order  = $cwb_entry->callbacks;
	ksort( $cwb_by_order, SORT_NUMERIC );
	foreach ( $cwb_by_order as $cwb_priority => $cwb_group ) {
		foreach ( $cwb_group as $cwb_one ) {
			list( $cwb_name, $cwb_file, $cwb_line ) = $cwb_describe( $cwb_one['function'] );
			foreach ( $cwb_paths as $cwb_path ) {
				if ( null !== $cwb_file && ( $cwb_file === $cwb_path || 0 === strpos( $cwb_file, $cwb_path . DIRECTORY_SEPARATOR ) ) ) {
					$cwb_inside = true;
				}
			}
			$cwb_file        = null === $cwb_file ? null : str_replace( '\\', '/', $cwb_file );
			$cwb_callbacks[] = array(
				'priority' => $cwb_priority,
				'callback' => $cwb_name,
				'file'     => null === $cwb_file ? null : ( 0 === strpos( $cwb_file, $cwb_root ) ? substr( $cwb_file, strlen( $cwb_root ) ) : $cwb_file ) . ':' . $cwb_line,
			);
		}
	}
	if ( ! $cwb_inside || ! $cwb_callbacks ) {
		continue;
	}
	$cwb_rows[] = array(
		'hook'      => $cwb_hook,
		'access'    => preg_match( '/^(wp_ajax_nopriv_|admin_post_nopriv_|wc_ajax_|woocommerce_api_)/', $cwb_hook ) ? 'anonymous' : 'signed-in',
		'callbacks' => $cwb_callbacks,
	);
}
usort(
	$cwb_rows,
	static function ( $a, $b ) {
		return strcmp( $a['hook'], $b['hook'] );
	}
);

// On its own line: a plugin may have printed something while WordPress loaded.
echo "\n", wp_json_encode( array( 'handlers' => $cwb_rows, 'count' => count( $cwb_rows ) ), JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES ), "\n";
