- **SEC-046 and SEC-050 gave results their measurement did not support.** The endpoint probe read a
  `400` as proof that an anonymous request got past authentication, but WordPress validates
  parameters before it checks permission: a `400` is now inconclusive. The sender list missed the
  address an SMTP plugin forces when that plugin is off in the copy, and FluentSMTP's always. The new
  `list-mail-senders.php` script applies the rules of WP Mail SMTP, Easy WP SMTP and FluentSMTP. `bin/mail-dns.mjs` passed an SPF record with `redirect=` without reading the
  record it names; it now follows it, and a target with no SPF record is a failure. The procedure
  also says where the copy's local sender goes when a real domain was already measured.
