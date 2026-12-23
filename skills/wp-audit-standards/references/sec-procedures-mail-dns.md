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
not the site's host, and often not the address written in the form: an SMTP plugin can replace it.
This applies each plugin's own rules (what it forces, what it excludes, its constants, FluentSMTP's
connections). It reads the site and writes nothing:

```bash
$WP eval-file ${CLAUDE_PLUGIN_ROOT}/skills/wp-cli-patterns/scripts/list-mail-senders.php
```

`senders` is what this site sends from now. `with` is the same list as each SMTP plugin that has
settings in the database would leave it, by plugin slug. `active` names the SMTP plugins that are on.
Another form or SMTP plugin keeps its sender in its own settings: read it there and add it.

**Choose the list to sort.** Take the first line that applies:

- Every plugin of `with` is in `active`, or `with` is empty: sort `senders`.
- A plugin of `with` is off only because this is a copy (`Clone-suppressed plugins` in your prompt):
  sort its list in `with` instead of `senders`. That is what production sends.
- It is off on production itself, or `Clone-suppressed plugins` is there without it: its settings are
  a leftover. Sort `senders`, and say so in `notes`.
- Nothing says why it is off (a copy, and the prompt has no `Clone-suppressed plugins` line): sort
  both lists, and say in `scope_notes` which plugin has to be checked in production.

Then sort the addresses before you run anything:

| Sender | What to do |
|---|---|
| on the site's domain, or on another domain the business owns | probe that domain, once per domain |
| on a free-mail domain (`gmail.com`, `outlook.com`...) or on a domain the business does not own | do not probe it: its records are the provider's, and they are what makes receivers refuse the message. For a form, SEC-050 `FAIL`; for `woocommerce`, STORE-008 already reports it, so do not repeat it |
| a mail tag the visitor fills in (`[your-email]`) | the same as a domain the business does not own |
| on the development domain of a clone | if the confirmed public URL names the domain, `core` is `wordpress@` that host: probe it. If not, see below |

**A sender on the development domain gets no row of its own when another domain was measured.** SEC-050
goes in one place only: with a `PASS` or a `FAIL` from a real domain, name the local sender in the
report's `scope_notes` ("`core` sends from the copy's domain here; check it in production"). SEC-050 is
`UNMEASURED` ("needs the production sending domain") only when no sender gave a `PASS` or a `FAIL`. A
form on a free-mail domain, or on one the business does not own, is a `FAIL` and counts as one.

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
| `dmarc` pass with `p=none` | a valid first step that only monitors: say so in `scope_notes`, never as a finding |
| `dkim` unmeasured | the selector is not known. It does not fail the check: name it in `scope_notes` |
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
