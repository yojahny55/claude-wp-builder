- **The browser suite's first run no longer installs what is already there, measures with
  placeholder selectors or times out blind on a slow host.** `bin/audit-suite.sh` uses `npm root -g`
  when it holds every package of the template's `package.json` (no `npm ci`; the override keeps
  precedence and incomplete globals are named). On the first run `bin/lib/detect-selectors.mjs`
  reads the home page and fits `selectors.logoLink` (`a[rel=home]` in the header, or the header
  link to the home URL) and `selectors.actionElements` (the site's button classes) in place of the
  `example.com` placeholders, and refuses to run with exit 6, naming the keys, when it cannot
  (`--allow-placeholder-selectors` runs anyway). Retries are 0 in `playwright.guard.config.js`
  (`--retries <n>` restores them): a failing criterion is a finding, and the retry doubled the time
  of every failing page. A home page slower than 1.5 s to first byte raises `--timeout` in
  proportion (max 600 s), blocks third parties and sets `--settle 10` unless passed, and a timed-out
  run prints the `--block-third-party --timeout <n> --settle <n>` flags to try.
