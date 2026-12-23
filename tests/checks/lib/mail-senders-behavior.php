<?php
/**
 * Behavioral test for list-mail-senders.php.
 *
 * Runs the real script against stubbed WordPress functions and compares the address it prints for
 * each message. Every case is one PHP process, because WPMS_ON and the script's own exit cannot be
 * undone. With an argument, this file is that process.
 */

$form = static function ( $sender, $second = null ) {
	$meta = array( '_mail' => array( 'sender' => $sender ) );
	if ( null !== $second ) {
		$meta['_mail_2'] = $second;
	}
	return $meta;
};
$smtp   = static function ( $mail ) {
	return array( 'mail' => $mail );
};
$fluent = static function ( $settings, $more = array() ) {
	return array(
		'fluentmail-settings' => $more + array(
			'connections' => array(
				'one' => array( 'provider_settings' => array( 'sender_email' => 'one@shop.com', 'provider' => 'smtp', 'force_from_email' => 'yes' ) ),
				'two' => array( 'provider_settings' => $settings + array( 'sender_email' => 'two@shop.com', 'provider' => 'smtp' ) ),
			),
			'mappings'    => array( 'Sales@shop.com' => 'one', 'gone@shop.com' => 'deleted' ),
			'misc'        => array( 'default_connection' => 'two' ),
		),
	);
};
$forms = array( 7 => $form( 'Shop <sales@shop.com>' ), 8 => $form( 'gone@shop.com' ) );
$force = array( 'from_email' => 'forced@shop.com', 'from_email_force' => true );
$core  = 'wordpress@site.test';

// name => array( site, array( 'path in the output' => address ) ).
$cases = array(
	'no SMTP plugin'               => array(
		array(
			'forms'   => array( 7 => $form( 'Shop <sales@shop.com>', array( 'active' => false, 'sender' => 'x@shop.com' ) ), 8 => $form( '[_site_admin_email]', array( 'active' => true, 'sender' => '[your-email]' ) ) ),
			'woo'     => true,
			'options' => array( 'admin_email' => 'admin@shop.com', 'woocommerce_email_from_address' => 'store@shop.com' ),
		),
		array( 'senders' => array( 'core' => $core, 'cf7:7_mail' => 'sales@shop.com', 'cf7:8_mail' => 'admin@shop.com', 'cf7:8_mail_2' => '[your-email]', 'woocommerce' => 'store@shop.com' ), 'with' => array(), 'active' => array() ),
	),
	'the filter of an active one'  => array(
		array( 'forms' => $forms, 'filter' => 'filtered@shop.com', 'options' => array( 'active_plugins' => array( 'akismet/akismet.php', 'post-smtp/postman-smtp.php' ) ) ),
		array( 'senders.core' => 'filtered@shop.com', 'senders.cf7:7_mail' => 'filtered@shop.com', 'active' => array( 'post-smtp/postman-smtp.php' ) ),
	),
	'active for the whole network' => array(
		array( 'network' => array( 'wp-mail-smtp/wp_mail_smtp.php' => 1 ) ),
		array( 'active' => array( 'wp-mail-smtp/wp_mail_smtp.php' ) ),
	),
	'forced, and off here'         => array(
		array( 'forms' => $forms, 'options' => array( 'wp_mail_smtp' => $smtp( $force ) ) ),
		array( 'senders.cf7:7_mail' => 'sales@shop.com', 'with.wp-mail-smtp.cf7:7_mail' => 'forced@shop.com', 'with.wp-mail-smtp.core' => 'forced@shop.com' ),
	),
	'forced, with exclusions'      => array(
		array( 'forms' => $forms, 'options' => array( 'easy_wp_smtp' => $smtp( $force + array( 'from_email_force_exclude_emails' => 'a@b.com, sales@shop.com' ) ) ) ),
		array( 'with.easy-wp-smtp.cf7:7_mail' => 'sales@shop.com', 'with.easy-wp-smtp.cf7:8_mail' => 'forced@shop.com' ),
	),
	'not forced'                   => array(
		array( 'forms' => $forms, 'options' => array( 'wp_mail_smtp' => $smtp( array( 'from_email_force' => false ) + $force ) ) ),
		array( 'with.wp-mail-smtp.cf7:7_mail' => 'sales@shop.com', 'with.wp-mail-smtp.core' => 'forced@shop.com' ),
	),
	'constants'                    => array(
		array( 'forms' => $forms, 'constants' => array( 'WPMS_ON' => true, 'WPMS_MAIL_FROM' => 'constant@shop.com', 'WPMS_MAIL_FROM_FORCE' => true ) ),
		array( 'with.wp-mail-smtp.cf7:7_mail' => 'constant@shop.com' ),
	),
	'constants switched off'       => array(
		array( 'constants' => array( 'WPMS_ON' => false, 'WPMS_MAIL_FROM' => 'constant@shop.com', 'WPMS_MAIL_FROM_FORCE' => true ) ),
		array( 'with' => array() ),
	),
	'FluentSMTP, mapped or default' => array(
		array( 'forms' => $forms, 'options' => $fluent( array( 'force_from_email' => 'yes' ) ) ),
		array( 'senders.cf7:8_mail' => 'gone@shop.com', 'with.fluent-smtp.cf7:7_mail' => 'sales@shop.com', 'with.fluent-smtp.cf7:8_mail' => 'two@shop.com', 'with.fluent-smtp.core' => 'two@shop.com' ),
	),
	'FluentSMTP, not forced'       => array(
		array( 'forms' => $forms + array( 9 => $form( $core ) ), 'options' => $fluent( array( 'force_from_email' => 'no' ) ) ),
		array( 'with.fluent-smtp.cf7:8_mail' => 'gone@shop.com', 'with.fluent-smtp.cf7:9_mail' => $core, 'with.fluent-smtp.core' => 'two@shop.com' ),
	),
	'FluentSMTP, not forced, and a filter in the theme' => array(
		array( 'filter' => 'theme@shop.com', 'options' => $fluent( array( 'force_from_email' => 'no' ) ) ),
		array( 'with.fluent-smtp.core' => 'theme@shop.com' ),
	),
	'FluentSMTP, a provider that always forces' => array(
		array( 'forms' => $forms, 'options' => $fluent( array( 'force_from_email' => 'no', 'provider' => 'mailgun' ) ) ),
		array( 'with.fluent-smtp.cf7:8_mail' => 'two@shop.com' ),
	),
	'FluentSMTP, active'           => array(
		array( 'forms' => $forms, 'options' => $fluent( array() ) + array( 'active_plugins' => array( 'fluent-smtp/fluent-smtp.php' ) ) ),
		array( 'senders.cf7:7_mail' => 'sales@shop.com', 'senders.cf7:8_mail' => 'two@shop.com' ),
	),
);

if ( isset( $argv[1] ) ) {
	$site = $cases[ $argv[1] ][0];
	define( 'ABSPATH', '/' );
	foreach ( isset( $site['constants'] ) ? $site['constants'] : array() as $name => $value ) {
		define( $name, $value );
	}
	if ( ! empty( $site['woo'] ) ) {
		class_alias( 'stdClass', 'WooCommerce' );
	}
	function network_home_url() {
		return 'https://www.site.test/';
	}
	function wp_parse_url( $url, $part ) {
		return parse_url( $url, $part );
	}
	function get_posts() {
		$ids = array_keys( isset( $GLOBALS['site']['forms'] ) ? $GLOBALS['site']['forms'] : array() );
		return array_map(
			static function ( $id ) {
				return (object) array( 'ID' => $id );
			},
			$ids
		);
	}
	function get_post_meta( $id, $key ) {
		$meta = $GLOBALS['site']['forms'][ $id ];
		return isset( $meta[ $key ] ) ? $meta[ $key ] : '';
	}
	function get_option( $name ) {
		return isset( $GLOBALS['site']['options'][ $name ] ) ? $GLOBALS['site']['options'][ $name ] : false;
	}
	function get_site_option( $name, $default ) {
		return isset( $GLOBALS['site']['network'] ) ? $GLOBALS['site']['network'] : $default;
	}
	function apply_filters( $hook, $value ) {
		return isset( $GLOBALS['site']['filter'] ) ? $GLOBALS['site']['filter'] : $value;
	}
	function wp_json_encode( $value ) {
		return json_encode( $value );
	}
	require dirname( __DIR__, 3 ) . '/skills/wp-cli-patterns/scripts/list-mail-senders.php';
	exit;
}

$bad = 0;
foreach ( $cases as $name => $case ) {
	$raw = (string) shell_exec( escapeshellarg( PHP_BINARY ) . ' -d display_errors=1 -d error_reporting=-1 ' . escapeshellarg( __FILE__ ) . ' ' . escapeshellarg( $name ) );
	$out = json_decode( $raw, true );
	if ( ! is_array( $out ) ) {
		echo "$name: the script did not print one JSON object: $raw\n";
		$bad = 1;
		continue;
	}
	foreach ( $case[1] as $path => $want ) {
		$got = $out;
		foreach ( explode( '.', $path ) as $key ) {
			$got = is_array( $got ) && isset( $got[ $key ] ) ? $got[ $key ] : null;
		}
		if ( $got !== $want ) {
			echo "$name: $path is " . json_encode( $got ) . ', expected ' . json_encode( $want ) . "\n";
			$bad = 1;
		}
	}
}
exit( $bad );
