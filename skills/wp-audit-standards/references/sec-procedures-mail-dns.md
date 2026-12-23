# Security procedure — SPF and DMARC of the sending domain (SEC-050)

Part of the `wp-audit-standards` skill. Read before SEC-050. The agent's Tier 2 table holds the row; this file holds how to list the real senders, the probe command, how to read its report and the fix text.

## Contents

- List the real senders
- Run the probe
- Reading the report
- Fix text

### Procedure — SEC-050 (can receivers trust the domain the site sends from)

A contact form or a store can have a correct sender address and its messages still land in spam,
because the domain publishes no SPF or DMARC record. The site's code and options do not show it:
the answer is in the public DNS of the sending domain.

**List the real senders.** The domain to check is the one in the `From` address, which is often
not the site's host. An SMTP plugin can force one address for everything through `wp_mail_from`,
so each address goes through that filter. This reads and writes nothing:

```bash
$WP eval '
$real = static function ( $sender ) {
	$sender = str_replace( "[_site_admin_email]", get_option( "admin_email" ), (string) $sender );
	$email  = preg_match( "/<([^<>]*)>\s*$/", $sender, $m ) ? $m[1] : trim( $sender );
	return apply_filters( "wp_mail_from", $email );
};
$host = preg_replace( "/^www\./", "", (string) wp_parse_url( home_url(), PHP_URL_HOST ) );
$out  = array( "core" => $real( "wordpress@" . $host ) );
foreach ( get_posts( array( "post_type" => "wpcf7_contact_form", "numberposts" => -1, "post_status" => "any" ) ) as $f ) {
	foreach ( array( "_mail", "_mail_2" ) as $k ) {
		$mail = get_post_meta( $f->ID, $k, true );
		if ( ! is_array( $mail ) || ( "_mail_2" === $k && empty( $mail["active"] ) ) ) {
			continue;
		}
		$out[ "cf7:" . $f->ID . $k ] = $real( isset( $mail["sender"] ) ? $mail["sender"] : "" );
	}
}
if ( class_exists( "WooCommerce" ) ) {
	$out["woocommerce"] = $real( get_option( "woocommerce_email_from_address" ) );
}
// The address an SMTP plugin forces, read from its settings: a copy often has the plugin off.
foreach ( array( "wp_mail_smtp", "easy_wp_smtp" ) as $name ) {
	$o = get_option( $name );
	if ( ! empty( $o["mail"]["from_email"] ) && ! empty( $o["mail"]["from_email_force"] ) ) {
		$out[ "forced:" . $name ] = $o["mail"]["from_email"];
	}
}
$o = get_option( "fluentmail-settings" );
foreach ( isset( $o["connections"] ) ? (array) $o["connections"] : array() as $id => $c ) {
	$s = isset( $c["provider_settings"] ) ? $c["provider_settings"] : array();
	if ( ! empty( $s["sender_email"] ) && ( ! isset( $s["force_from_email"] ) || "no" !== $s["force_from_email"] ) ) {
		$out[ "forced:fluent-smtp:" . $id ] = $s["sender_email"];
	}
}
$out["smtp_active"] = array_values( preg_grep( "/smtp/", (array) get_option( "active_plugins" ) ) );
echo wp_json_encode( $out );'
```

Another form or SMTP plugin keeps its sender in its own settings: read it there and add it.

**A `forced:` address replaces the others.** The filter shows it only while its plugin is active, and
FluentSMTP applies it later, outside the filter. So when the plugin of a `forced:` entry is in
`smtp_active`, or is off only because this is a copy (`Clone-suppressed plugins` in your prompt), that
address is the sender of every message and the only one to sort below. With several FluentSMTP
connections, keep every one that is in use. When the plugin is neither, the setting is a leftover:
ignore it and say so in the notes. When nothing says why the plugin is off, sort both the forced
address and the others, and say in the notes which plugin has to be checked in production.

Then sort the addresses before you run anything:

| Sender | What to do |
|---|---|
| on the site's domain, or on another domain the business owns | probe that domain, once per domain |
| on a free-mail domain (`gmail.com`, `outlook.com`...) or on a domain the business does not own | do not probe it: its records are the provider's, and they are what makes receivers refuse the message. For a form, SEC-050 `FAIL`; for `woocommerce`, STORE-008 already reports it, so do not repeat it |
| a mail tag the visitor fills in (`[your-email]`) | the same as a domain the business does not own |
| on the development domain of a clone | if the confirmed public URL names the domain, `core` is `wordpress@` that host: probe it. If not, see below |

**A sender on the development domain gets no row of its own when another domain was measured.** SEC-050
goes in one place only: with a `PASS` or a `FAIL` from a real domain, name the local sender in the
report's `notes` ("`core` sends from the copy's domain here; check it in production"). Only when no
real domain could be probed is SEC-050 `UNMEASURED` ("needs the production sending domain").

**Run the probe,** once per domain:

```bash
node ${CLAUDE_PLUGIN_ROOT}/bin/mail-dns.mjs "<domain-or-address>" --json
```

- It asks the DNS resolver of this machine for TXT records. It sends no message and does not
  contact the site, so it does not go through `bin/prod-gate.sh`.
- `--selector <name>` adds DKIM. Pass it only when the selector is known: from the mail service's
  panel, the SMTP plugin's settings or the `DKIM-Signature` header of a real message. Never guess
  one: a wrong selector reads as a missing key.
- `--server <ip>` asks another resolver. Use it to confirm a "no record" when this machine is on
  an office network that serves the same domain from an internal zone.
- Exit `0` no failure, `1` a failure, `2` nothing failed and a lookup could not be measured, `64`
  usage, `3` crash.

**Reading the report.** `verdict` holds the SEC-050 result: copy its `status`, `severity`,
`resource` and `message` or `reason`, and quote the `record` as the evidence, with the sender that
uses the domain. One finding per domain.

| Result | Meaning |
|---|---|
| `spf` fail | no SPF record, more than one (receivers treat it as an error), or `+all`, which authorises every server |
| `spf` with `redirect=` | the policy is the other domain's record, and the tool reads it: the result, a missing record included, is that record's |
| `dmarc` fail | no record on the domain or on a parent, more than one, or no valid `p=` |
| `dmarc` pass with `p=none` | a valid first step that only monitors: say so in the notes, never as a finding |
| `dkim` unmeasured | the selector is not known. It does not fail the check: name it in the notes |
| any `unmeasured` with a DNS error | the lookup failed. It is not a missing record, and it is never a pass |

A pass says that the records exist. It does not say that they authorise the server that sends
this site's mail: that needs a real message and its `Authentication-Results` header.

**Fix text.** `Fix: manual`, `Owner: manual`, always, and `Design impact: false`. Never change a DNS
record, and never write a finished SPF value as if it were known: it depends on every service that
sends mail for the domain, and a record that leaves one out breaks that service.

- No SPF: whoever runs the DNS publishes one TXT record that starts with `v=spf1`, names each
  service that sends for the domain (hosting, mailbox provider, newsletter) with the `include:` that
  service documents, and ends in `~all` or `-all`.
- More than one SPF: join them into one record.
- No DMARC: publish `_dmarc.<domain>` with `v=DMARC1; p=none; rua=mailto:<a mailbox they read>`,
  read the reports, then move to `quarantine` or `reject`.
- A form that sends from a free-mail address or from the visitor's: set `mail.sender` to an address
  on the site's domain and put the visitor in `Reply-To` (`agents/wp-cf7.md`).
