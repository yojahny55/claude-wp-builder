<?php
/**
 * List the address each message of the site is really sent from.
 *
 * Usage: wp eval-file list-mail-senders.php
 *
 * Read-only: it reads options and post meta, sends nothing and calls no service.
 * Prints one JSON object:
 *
 *   senders  what this site sends from now: WordPress itself, every Contact Form 7 form and the
 *            WooCommerce emails, after the filters and the SMTP plugin that is active
 *   with     the same list as each SMTP plugin whose settings are in the database would leave it,
 *            by plugin slug. It is what production sends when the plugin is off only because this
 *            is a copy
 *   active   the SMTP plugins that are active here
 *
 * It knows WP Mail SMTP, Easy WP SMTP and FluentSMTP. An address with a mail tag (`[your-email]`)
 * is printed as it is stored.
 *
 * WHY THIS EXISTS. The sender written in a form is often not the one the message carries. An SMTP
 * plugin replaces it, and each does it by its own rules: only when the setting forces it, except
 * for a list of addresses, or by the connection the address is mapped to. A copy has the plugin
 * off, so reading the form there names a domain that production never sends from.
 */

if ( ! defined( 'ABSPATH' ) ) {
	exit( 1 );
}

$cwb_host    = preg_replace( '/^www\./', '', (string) wp_parse_url( network_home_url(), PHP_URL_HOST ) );
$cwb_default = 'wordpress@' . $cwb_host;

$cwb_raw = array( 'core' => $cwb_default );
foreach ( get_posts( array( 'post_type' => 'wpcf7_contact_form', 'numberposts' => -1, 'post_status' => 'any' ) ) as $cwb_form ) {
	foreach ( array( '_mail', '_mail_2' ) as $cwb_key ) {
		$cwb_mail = get_post_meta( $cwb_form->ID, $cwb_key, true );
		if ( ! is_array( $cwb_mail ) || ( '_mail_2' === $cwb_key && empty( $cwb_mail['active'] ) ) ) {
			continue;
		}
		$cwb_raw[ 'cf7:' . $cwb_form->ID . $cwb_key ] = isset( $cwb_mail['sender'] ) ? (string) $cwb_mail['sender'] : '';
	}
}
if ( class_exists( 'WooCommerce' ) ) {
	$cwb_raw['woocommerce'] = (string) get_option( 'woocommerce_email_from_address' );
}

// `Name <a@b.c>` to `a@b.c`, as wp_mail() does, then the filter an active plugin forces it through.
$cwb_now = array();
foreach ( $cwb_raw as $cwb_id => $cwb_sender ) {
	$cwb_sender         = str_replace( '[_site_admin_email]', (string) get_option( 'admin_email' ), $cwb_sender );
	$cwb_now[ $cwb_id ] = (string) apply_filters( 'wp_mail_from', preg_match( '/<([^<>]*)>\s*$/', $cwb_sender, $cwb_m ) ? $cwb_m[1] : trim( $cwb_sender ) );
}

$cwb_rules = array();

// WP Mail SMTP and Easy WP SMTP: the forced address, except for the excluded ones; without
// forcing, only WordPress's own default address is replaced.
foreach ( array( 'wp_mail_smtp', 'easy_wp_smtp' ) as $cwb_name ) {
	$cwb_o    = get_option( $cwb_name );
	$cwb_mail = is_array( $cwb_o ) && isset( $cwb_o['mail'] ) && is_array( $cwb_o['mail'] ) ? $cwb_o['mail'] : array();
	$cwb_from = isset( $cwb_mail['from_email'] ) ? (string) $cwb_mail['from_email'] : '';
	$cwb_all  = ! empty( $cwb_mail['from_email_force'] );
	// Constants in wp-config.php win over the stored value, and are read only when *_ON is true.
	$cwb_const = 'wp_mail_smtp' === $cwb_name ? 'WPMS' : 'EASY_WP_SMTP';
	if ( defined( $cwb_const . '_ON' ) && true === constant( $cwb_const . '_ON' ) ) {
		if ( defined( $cwb_const . '_MAIL_FROM' ) && constant( $cwb_const . '_MAIL_FROM' ) ) {
			$cwb_from = (string) constant( $cwb_const . '_MAIL_FROM' );
		}
		if ( defined( $cwb_const . '_MAIL_FROM_FORCE' ) && in_array( constant( $cwb_const . '_MAIL_FROM_FORCE' ), array( true, 'true' ), true ) ) {
			$cwb_all = true;
		}
	}
	if ( '' === $cwb_from ) {
		continue;
	}
	$cwb_skip = isset( $cwb_mail['from_email_force_exclude_emails'] ) ? array_filter( array_map( 'trim', explode( ',', (string) $cwb_mail['from_email_force_exclude_emails'] ) ) ) : array();

	$cwb_rules[ str_replace( '_', '-', $cwb_name ) ] = static function ( $email ) use ( $cwb_from, $cwb_all, $cwb_skip, $cwb_default ) {
		if ( $cwb_all ) {
			return in_array( $email, $cwb_skip, true ) ? $email : $cwb_from;
		}
		return $email === $cwb_default ? $cwb_from : $email;
	};
}

// FluentSMTP: an address mapped to a connection is kept. Any other goes out through the default
// connection, as that connection's sender unless the connection can and does turn forcing off.
// A message with no From header (`core`) starts from that sender and then goes through the filter;
// `wordpress@` written in a form is a From header like any other.
$cwb_o = get_option( 'fluentmail-settings' );
if ( is_array( $cwb_o ) && ! empty( $cwb_o['connections'] ) && is_array( $cwb_o['connections'] ) ) {
	$cwb_id   = isset( $cwb_o['misc']['default_connection'] ) ? $cwb_o['misc']['default_connection'] : '';
	$cwb_conn = isset( $cwb_o['connections'][ $cwb_id ] ) ? $cwb_o['connections'][ $cwb_id ] : reset( $cwb_o['connections'] );
	$cwb_set  = isset( $cwb_conn['provider_settings'] ) && is_array( $cwb_conn['provider_settings'] ) ? $cwb_conn['provider_settings'] : array();
	$cwb_from = isset( $cwb_set['sender_email'] ) ? (string) $cwb_set['sender_email'] : '';
	$cwb_any  = isset( $cwb_set['force_from_email'] ) && 'no' === $cwb_set['force_from_email']
		&& in_array( isset( $cwb_set['provider'] ) ? $cwb_set['provider'] : '', array( 'smtp', 'ses', 'tosend', 'default' ), true );
	$cwb_map  = array();
	foreach ( isset( $cwb_o['mappings'] ) ? (array) $cwb_o['mappings'] : array() as $cwb_address => $cwb_to ) {
		if ( isset( $cwb_o['connections'][ $cwb_to ] ) ) {
			$cwb_map[] = strtolower( $cwb_address );
		}
	}
	if ( '' !== $cwb_from ) {
		$cwb_rules['fluent-smtp'] = static function ( $email, $id ) use ( $cwb_from, $cwb_any, $cwb_map ) {
			if ( 'core' === $id ) {
				$email = (string) apply_filters( 'wp_mail_from', $cwb_from );
			}
			return $cwb_any || in_array( strtolower( $email ), $cwb_map, true ) ? $email : $cwb_from;
		};
	}
}

$cwb_active = array_merge( (array) get_option( 'active_plugins' ), array_keys( (array) get_site_option( 'active_sitewide_plugins', array() ) ) );
$cwb_active = array_values( preg_grep( '/smtp/i', $cwb_active ) );
$cwb_with   = array();
foreach ( $cwb_rules as $cwb_name => $cwb_rule ) {
	foreach ( $cwb_now as $cwb_id => $cwb_email ) {
		$cwb_with[ $cwb_name ][ $cwb_id ] = $cwb_rule( $cwb_email, $cwb_id );
	}
}
// FluentSMTP replaces wp_mail() and picks the sender after the filter, so the filter does not show it.
if ( isset( $cwb_with['fluent-smtp'] ) && preg_grep( '#^fluent-smtp/#', $cwb_active ) ) {
	$cwb_now = $cwb_with['fluent-smtp'];
}

echo wp_json_encode(
	array(
		'senders' => $cwb_now,
		'with'    => (object) $cwb_with,
		'active'  => $cwb_active,
	)
), "\n";
