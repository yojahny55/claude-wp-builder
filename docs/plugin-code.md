# The executable code this plugin ships

Moved out of `CLAUDE.md`, which keeps the short version. Almost everything in the repo is
markdown; this is the rest.

The root `package.json` is dev tooling only, pinning the `playwright-core` that
`bin/demo-verify.mjs`, `bin/composition-preview.mjs` and the browser checks already import. It
is never shipped to a user's project and nothing in `commands/`, `agents/` or `skills/` requires
it — those tools each resolve it through a ladder and degrade when it is absent. It is committed
because the dependency existed either way and pinning it nowhere made "works on my machine" the
contract.

## `bin/*.sh`

Env setup, ffmpeg wrappers and gate scripts, invoked by commands: `wp-env-setup`
(its `doctor` is the read-only half: why a local site does not open),
`wp-cinematic-encode`, `composition-gate`, `doc-sync-check`, `geo-scan`,
`tailwind-native-check`, `tailwind-rebuild`, `design-md-index`, `domains-import`,
`store-kit-sync`, `changelog-release` (compiles `changes/*.md` at release), `release` (bumps the four version
references and runs it, on a `release/X.Y.Z` branch), `audit-suite`
(scaffolds and runs the Playwright audit suite), `clone-preflight` (does the audited host
serve the site's own internal URLs), `clone-destination` (what `/wp-clone` would replace: empty, fresh or
occupied), `prod-gate` (serializes and paces every audit request
to a production host; `--report` sums the commands it sent and refused) and `wp-quiet` (runs a WP-CLI command without the PHP diagnostics
a noisy plugin prints on stdout, keeping its exit code).

## `bin/*.mjs`

Node tools a command runs and reads the exit code of. These carry real logic, and several are
load-bearing gates rather than helpers:

- `wp-config.mjs` — the single definition of a valid `.wp-create.json`. `doctor <project>` runs all
  its read-only checks in one call (manifest, generated context block, drift, tool state not in
  `.gitignore`, files a killed writer left) and names the fix for each row that is not `ok`.
- `demo-verify.mjs` — the browser walk behind `/wp-demo-verify` and craft mode's probe,
  Chromium plus an existing Firefox; `css-contour-lint.mjs` is its static cross-engine companion.
- `css-leak-check.mjs` — the parity gate's CSS collision scan: the same class defined in two
  component files with different values, where one of them is not scoped to its page.
- `tailwindify-parity.mjs` — computed-style comparison during CSS conversion.
- `image-gen.mjs` — the image generator and its cost/key handling.
- `composition-preview.mjs` — renders `skills/wp-demo-craft/compositions/` previews.
- `theme-template-check.mjs` — the ABSPATH, compiled-class, widget-script and PHP-trap gate behind
  `/wp-finalize` Check 4 and the practices audit.
- `link-sweep.mjs` — the audits' link sweep, with the 4-in-flight cap, sampling, clone-origin
  and CDN-challenge rules built in. `--report-redirects` adds every redirect chain, flagged.
- `head-sweep.mjs` — the SEO audit's title, description, H1 and breadcrumb of every sitemap URL as served,
  with the count each finding is later resolved against.
- `canary.mjs` — post-deploy check behind `/wp-update` Step 8: snapshots a live site's key
  pages (status, console errors, failed same-site requests, landmarks) before a push and
  compares them after.
- `deploy.mjs` — `/wp-deploy`'s gate and record. `check` reads the site through WP-CLI and an
  EnvSync plan, and refuses clone marks, anonymized customers and indexing, launch or payment
  settings; `open`, `push` and `close` keep `~/.wp-deploys/<slug>-<UTC>-<env>/deploy.json`.
- `h2-proxy.mjs` — HTTP/2 + brotli proxy in front of a local site for Lighthouse runs.
- `editor-palette.mjs` — writes the `@theme` colours to `inc/editor-palette.php`, the block editor's
  palette; `--check` says whether it is out of date.
- `contrast-propose.mjs` — palette proposal for failing contrast pairs.
- `ux-probe.mjs` — the usability audit's page harness: one browser launch per run, built-in DOM
  probes, site probes from a module, and the 3-launch / 15-minute / 2-attempt budget enforced
  through a state file.
- `focus-probe.mjs` — the accessibility audit's focus check (A11Y-075): focuses every visible form
  field and reports the ones that show more than one ring, wrappers and pseudo-elements included.
- `consent-probe.mjs` — the security audit's first-visit probe (SEC-047 to SEC-049): trackers,
  cookies and storage before the visitor answers the cookie notice, and whether the notice can be
  refused. Records and stops tracker requests, presses nothing, and refuses a public host outside
  `prod-gate.sh`. The lists are `bin/lib/trackers.json`, the rules `bin/lib/consent.mjs`.
- `mail-dns.mjs` — SPF, DMARC and, with `--selector`, DKIM of a sending domain (SEC-050), read
  through the machine's resolver. Only ENOTFOUND and ENODATA mean "no record"; any other failure is
  unmeasured. It changes no record. The rules are `bin/lib/mail-dns.mjs`.
- `style-diff.mjs` — before/after computed-style snapshots and diff with a two-baseline noise
  filter: the measurement behind "a tag swap is a visual change".
- `section-diff.mjs` — one built section against its demo section, pixel by pixel per viewport
  (pixelmatch over the shared area, width and height deltas apart), with demo, site and diff images.
- `demo-scripts.mjs` — the inline JavaScript bodies of a demo page (no `src`, no JSON-LD,
  comments dropped), optionally filtered by a regex: which scripts touch a section.
- `export-platform.mjs` — the commands as `AGENTS.md`, Cursor rules (`.cursor/rules/*.mdc`) or Gemini
  CLI commands (`GEMINI.md`, `.gemini/commands/*.toml`) for agents other than Claude Code, paths absolute.
- `theme-screenshot.mjs` — the theme's 1200x900 `screenshot.png` from the built homepage.
- `store-layer-check.mjs` — `/wp-yolo`'s store layer: whether the `Section: Store demo` of a
  theme's `store.css` holds rules, all scoped to a store body class, without `!important`, under
  an untouched base.
- `woo-verify.mjs` — `/wp-woo-verify`: a store checked from outside (setup's dry run, the store
  pages, the shop, a Store API cart, and with `--order` a local test order it deletes), with
  `skills/wp-woocommerce/scripts/woo-verify.php` on the WordPress side.
- `woo-launch.mjs` — `/wp-woo-launch`: a store taken live on production (live keys and the store
  audit checked first, a pre-launch backup, Stripe, cash on delivery and Turnstile switched in
  order with coming soon off last, a verify of the live store that puts coming soon back when it
  fails, and `store.launch` recorded), with `skills/wp-woocommerce/scripts/woo-launch.php` on the
  WordPress side.
- `decision-sheet.mjs` — the approval page for `design_impact` findings and the parser for its
  answers.
- `audit-report.mjs` — renders an audit run into a dated Markdown and HTML deliverable.
- `audit-coverage.mjs` — `/wp-audit` Step 6.8: how much of each agent's catalog the run executed.
- `audit-runbook.mjs` — renders the replay record of an audit's fixes as an ordered production
  runbook.
- `assets-fresh.mjs` — fails when a theme's critical CSS cuts no longer match the sheet they
  were cut from.
- `wp-status.mjs` — the read-only `/wp-status` report.
- `demo-sections.mjs` — the read-only `/wp-section --list`: a demo's sections and delimiter
  defects.
- `family-lint.mjs` — glass, rounded bordered cards and extra accents in a craft demo, reported
  to the `/wp-demo` critique and never blocking.

`bin/lib/` holds what they share.

## PHP and the rest

- `skills/wp-polylang/scripts/*.php` and `skills/wp-woocommerce/scripts/*.php` — run inside a
  real WordPress via `wp eval-file`.
- `plugins/store-kit/` — a WordPress plugin copied into stores by `/wp-create` and
  `/wp-woo-setup` through `bin/store-kit-sync.sh`: catalog mode, and Stripe keys read from
  `wp-config.php` instead of the database. Held to the PHP 7.4 floor, and exercised against a
  real WooCommerce in the fixture.
- `plugins/store-polylang/` — the Polylang (free) and WooCommerce bridge, copied the same way
  (`bin/store-kit-sync.sh <plugins-dir> store-polylang`) when Polylang is active: product
  translations with shared data and stock, store pages and cart per language, the order
  language. Same PHP 7.4 floor; unit tests in `tests/store-polylang/`, integration in the fixture.
- `starter-theme/**` — PHP copied into user projects (never executed here).
- `templates/agentic/agentic.php` — the theme's `inc/agentic.php`, copied whole by the
  `wp-agentic-surfaces` agent with its tokens substituted (never executed here).
