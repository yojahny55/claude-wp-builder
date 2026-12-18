// Plugin-owned wrapper around the vendored playwright.config.js: the same config plus the
// timeout guard (guard/timeout-guard.js). It lives beside the vendored file instead of inside
// it so the vendored config stays byte-identical to its upstream.
const { defineConfig } = require('@playwright/test');
const base = require('./playwright.config');

// retries: 0. A failing audit criterion is a finding, not a flake: the vendored config's one
// retry re-ran every failing page from the start, which doubled the time of a run against a slow
// host (about 5.5 minutes a page against production) and changed no result. bin/audit-suite.sh
// --retries <n> puts it back for a run that wants it (the command line wins over this value).
module.exports = defineConfig({
  ...base,
  retries: 0,
  reporter: [...(base.reporter || [['list']]), [require.resolve('./guard/timeout-guard')]],
});
