- **The audit reads the DNS of the domain that sends the site's mail (SEC-050).** A form or a
  store could pass every check while its messages went to spam, because nothing looked at SPF or
  DMARC. `bin/mail-dns.mjs` reads both for the address the site really sends from, and DKIM when
  the selector is given. A lookup that fails is reported as unmeasured, never as a missing record,
  and development domains are not looked up. It changes no DNS record: the fix is a text for
  whoever runs the domain.
