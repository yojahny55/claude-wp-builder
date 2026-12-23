<?php
/**
 * Behavioral test for list-request-handlers.php.
 *
 * Runs the real script against a stubbed hook table whose callbacks are declared in temporary
 * vendor and child-theme files. Each case is one PHP process, because constants and the script's
 * exit cannot be undone. With arguments, this file is that process: <case> <root> <paths...>.
 */

if ( isset( $argv[1] ) ) {
	define( 'ABSPATH', $argv[2] . '/' );
	function is_admin() {
		return 'front' !== $GLOBALS['argv'][1];
	}
	function wp_doing_ajax() {
		return 'no-ajax' !== $GLOBALS['argv'][1];
	}
	function wp_json_encode( $value, $flags = 0 ) {
		return json_encode( $value, $flags );
	}
	function hook( $name, $callback, $priority = 10 ) {
		if ( ! isset( $GLOBALS['wp_filter'][ $name ] ) ) {
			$GLOBALS['wp_filter'][ $name ] = (object) array( 'callbacks' => array() );
		}
		$GLOBALS['wp_filter'][ $name ]->callbacks[ $priority ][] = array( 'function' => $callback );
	}
	function WC() {
		return new class() {
			public function payment_gateways() {
				echo 'a gateway constructor called its provider';
				exit( 3 );
			}
		};
	}
	require ABSPATH . 'wp-content/plugins/vendor/vendor.php';
	require ABSPATH . 'wp-content/plugins/vendor-two/other.php';
	require ABSPATH . 'wp-content/themes/child/guard.php';
	hook( 'init', 'vendor_plain' );
	hook( 'woocommerce_api_pay', 'vendor_plain' );
	hook( 'wp_ajax_save', array( new Vendor(), 'save' ) );
	hook( 'wp_ajax_save', 'child_guard', 1 );
	hook( 'wp_ajax_nopriv_read', 'Vendor::read' );
	hook( 'wc_ajax_cart', array( 'Vendor', 'read' ) );
	hook( 'admin_post_form', $GLOBALS['vendor_closure'] );
	hook( 'admin_post_nopriv_form', new Vendor() );
	hook( 'wp_ajax_magic', array( new Vendor(), 'not_declared' ) );
	hook( 'wp_ajax_two', 'vendor_two' );
	hook( 'wp_ajax_child_only', 'child_guard' );
	$args = array_slice( $argv, 3 );
	require dirname( __DIR__, 3 ) . '/skills/wp-cli-patterns/scripts/list-request-handlers.php';
	exit;
}

$root = sys_get_temp_dir() . '/request-handlers-' . getmypid();
foreach ( array( 'plugins/vendor', 'plugins/vendor-two', 'themes/child' ) as $dir ) {
	mkdir( "$root/wp-content/$dir", 0777, true );
}
$files = array(
	'plugins/vendor/vendor.php'    => "<?php\nclass Vendor {\n\tpublic function save() {}\n\tpublic static function read() {}\n\tpublic function __invoke() {}\n\tpublic function __call( \$n, \$a ) {}\n}\nfunction vendor_plain() {}\n\$GLOBALS['vendor_closure'] = function () {};\n",
	'plugins/vendor-two/other.php' => "<?php\nfunction vendor_two() {}\n",
	'themes/child/guard.php'       => "<?php\nfunction child_guard() {}\n",
);
foreach ( $files as $name => $code ) {
	file_put_contents( "$root/wp-content/$name", $code );
}

$run = static function ( $case, $paths ) use ( $root ) {
	$cmd = array_merge( array( PHP_BINARY, '-d', 'display_errors=1', '-d', 'error_reporting=-1', __FILE__, $case, $root ), $paths );
	exec( implode( ' ', array_map( 'escapeshellarg', $cmd ) ) . ' 2>/dev/null', $lines, $code );
	return array( $code, json_decode( implode( "\n", $lines ), true ) );
};
$bad  = 0;
$same = static function ( $what, $got, $want ) use ( &$bad ) {
	if ( $got !== $want ) {
		echo "$what is " . json_encode( $got ) . ', expected ' . json_encode( $want ) . "\n";
		$bad = 1;
	}
};

$v = 'wp-content/plugins/vendor/vendor.php';
list( $code, $out ) = $run( 'ok', array( 'wp-content/plugins/vendor' ) );
$same( 'exit code', $code, 0 );
$got = array();
foreach ( isset( $out['handlers'] ) ? $out['handlers'] : array() as $row ) {
	$got[ $row['hook'] ] = array( $row['access'], array_map( static function ( $c ) {
		return $c['priority'] . ' ' . $c['file'];
	}, $row['callbacks'] ) );
}
$same(
	'handlers of one vendor plugin',
	$got,
	array(
		'admin_post_form'        => array( 'signed-in', array( "10 $v:9" ) ),
		'admin_post_nopriv_form' => array( 'anonymous', array( "10 $v:5" ) ),
		'wc_ajax_cart'           => array( 'anonymous', array( "10 $v:4" ) ),
		'woocommerce_api_pay'    => array( 'anonymous', array( "10 $v:8" ) ),
		'wp_ajax_magic'          => array( 'signed-in', array( "10 $v:2" ) ),
		'wp_ajax_nopriv_read'    => array( 'anonymous', array( "10 $v:4" ) ),
		'wp_ajax_save'           => array( 'signed-in', array( '1 wp-content/themes/child/guard.php:2', "10 $v:3" ) ),
	)
);
list( , $out ) = $run( 'ok', array() );
$same( 'count with no path', isset( $out['count'] ) ? $out['count'] : null, 9 );
foreach ( array( 'front' => array(), 'no-ajax' => array(), 'ok' => array( 'wp-content/plugins/missing' ) ) as $case => $paths ) {
	list( $code, $out ) = $run( $case, $paths );
	$same( "refusal ($case)", array( $code, $out ), array( 1, null ) );
}

foreach ( array_keys( $files ) as $name ) {
	unlink( "$root/wp-content/$name" );
}
foreach ( array( 'plugins/vendor', 'plugins/vendor-two', 'themes/child', 'plugins', 'themes', '' ) as $dir ) {
	rmdir( rtrim( "$root/wp-content/$dir", '/' ) );
}
rmdir( $root );
exit( $bad );
