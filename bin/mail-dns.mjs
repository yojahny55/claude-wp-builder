#!/usr/bin/env node
/**
 * mail-dns.mjs: can receivers tell the site's own mail from a forged one?
 *
 * Why: the audit read the sender address of the forms and of the store, and nothing read the
 * DNS that decides whether that address is believed. A form can pass every check and its
 * messages still land in spam, because the domain has no SPF or DMARC record.
 *
 *   node bin/mail-dns.mjs <domain|address> [--selector <name>] [--server <ip>] [--json]
 *
 * Reads TXT records through the machine's resolver, nothing else: no message is sent, the
 * site is not contacted and no record is changed. A failed lookup is `unmeasured`, never
 * "missing", and a development domain is not looked up. DKIM needs the selector the mail
 * service uses; without --selector it is listed as unmeasured and does not change the exit code.
 * --server asks another resolver: an office network can answer for its own domains from an
 * internal zone that lacks the public records.
 *
 * The rules are bin/lib/mail-dns.mjs.
 *
 * Exit codes: 0 no failure, 1 at least one failure, 2 nothing failed and a lookup could not be
 * measured, 3 crash, 64 usage.
 */
import './lib/stdio-blocking.mjs';
import { Resolver } from 'node:dns/promises';
import { isIP } from 'node:net';
import { checkDomain, senderDomain } from './lib/mail-dns.mjs';

const USAGE = 'usage: mail-dns.mjs <domain|address> [--selector <name>] [--server <ip>] [--json]';
function usage(msg) {
  process.stderr.write(`mail-dns: ${msg}\n${USAGE}\n`);
  process.exit(64);
}

const o = { json: false };
const argv = process.argv.slice(2);
for (let i = 0; i < argv.length; i++) {
  const a = argv[i];
  if (a === '--json') o.json = true;
  else if (a === '-h' || a === '--help') { process.stdout.write(`${USAGE}\n`); process.exit(0); }
  else if (a === '--selector') {
    o.selector = argv[++i];
    if (!/^[a-z0-9_-]+(\.[a-z0-9_-]+)*$/i.test(o.selector ?? '')) usage('--selector needs a DKIM selector name');
  } else if (a === '--server') {
    o.server = argv[++i];
    if (!isIP(o.server ?? '')) usage('--server needs the IP address of a resolver');
  } else if (a.startsWith('-')) usage(`unknown argument ${a}`);
  else if (o.input !== undefined) usage('one domain at a time');
  else o.input = a;
}
if (o.input === undefined) usage('a domain or a sender address is required');
const domain = senderDomain(o.input);
if (!domain) usage(`not a domain or an address: ${o.input}`);

try {
  const resolver = new Resolver({ timeout: 4000, tries: 2 });
  if (o.server) resolver.setServers([o.server]);
  const report = await checkDomain(domain, { selector: o.selector, resolveTxt: (name) => resolver.resolveTxt(name) });
  if (o.json) process.stdout.write(`${JSON.stringify(report, null, 2)}\n`);
  else {
    for (const key of ['spf', 'dmarc', 'dkim']) {
      const r = report[key];
      process.stdout.write(`${key.toUpperCase().padEnd(5)} ${r.status}: ${[r.message ?? r.reason, r.record, r.note].filter(Boolean).join(' -- ')}\n`);
    }
  }
  const { status } = report.verdict;
  process.exitCode = status === 'FAIL' ? 1 : status === 'UNMEASURED' ? 2 : 0;
} catch (e) {
  process.stderr.write(`mail-dns: ${e?.stack || e}\n`);
  process.exit(3);
}
