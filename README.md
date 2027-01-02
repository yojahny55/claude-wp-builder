

<div align="center">

<img src="docs/assets/banner.svg" alt="Claude WP Builder: demo HTML to production WordPress theme" width="100%">

# Claude WP Builder

**Demo HTML to production WordPress theme — automated.**

[![Version](https://img.shields.io/badge/version-1.51.2-blue.svg)](CHANGELOG.md)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
[![PRs Welcome](https://img.shields.io/badge/PRs-welcome-brightgreen.svg)](CONTRIBUTING.md)
[![Claude Code Plugin](https://img.shields.io/badge/Claude_Code-Plugin-blueviolet.svg)](https://docs.anthropic.com/en/docs/claude-code)

A Claude Code plugin that turns approved demo HTML into a complete WordPress theme — section by section, with ACF/SCF fields, bilingual support, SEO, and security — all from the command line.

[Quick Start](#installation) | [Workflows](docs/workflows.md) | [Commands](docs/commands.md) | [Architecture](#architecture) | [Cinematic Mode](docs/cinematic-mode.md) | [Contributing](CONTRIBUTING.md) | [All docs](docs/README.md) | [Backlog](BACKLOG.md)

</div>

---

### How It Works

You always start from a **demo**: a static HTML page (or folder of pages) that the client
approves first. The plugin then transcribes that demo into a WordPress theme. It never
invents design, so there is no path that begins at WordPress.

```
SETUP    /wp-create (optional)  →  /wp-init  →  /wp-context (optional, auto when docs/ exists)
                                       │
DEMO     have a mockup?   →  /wp-init path/to/mockup.html   (reads it, skips the interview)
         files in demo/?  →  /wp-polish demo/index.html
         nothing yet?     →  /wp-demo  |  /wp-cinematic-demo
                                       │
BUILD    A. /wp-yolo demo/            — whole multi-page demo → theme in one pass (runs B for you)
         B. /wp-header → /wp-footer → /wp-section … → /wp-page … → /wp-seed   (one piece at a time)
         C. /wp-cinematic-init → -encode → -scene → -seed         (scroll-driven video reel)
         store? pick a woo-* profile in /wp-create  →  /wp-woo-setup   (WooCommerce, any path)
                                       │
FINISH   /wp-finalize  →  /wp-demo-verify  →  /wp-audit (optional)
```

Full walkthrough of each path, with what is required, optional or automatic:
**[docs/workflows.md](docs/workflows.md)**.

## Installation

### Option 1: Plugin Marketplace (Recommended)

**Step 1 — Add the marketplace:**

```
/plugin marketplace add yojahny55/claude-wp-builder
```

**Step 2 — Install the plugin:**

```
/plugin install claude-wp-builder@claude-wp-builder
```

Or use the interactive UI: run `/plugin`, go to the **Discover** tab, and select **claude-wp-builder**.

### Option 2: Direct from CLI

```bash
claude --plugin-dir /path/to/claude-wp-builder
```

### Option 3: Project-level auto-install

Add to your project's `.claude/settings.json` so all collaborators get it automatically:

```json
{
  "extraKnownMarketplaces": {
    "claude-wp-builder": {
      "source": {
        "source": "github",
        "repo": "yojahny55/claude-wp-builder"
      }
    }
  },
  "enabledPlugins": {
    "claude-wp-builder@claude-wp-builder": true
  }
}
```

### Updating and uninstalling

- **Marketplace install:** run `/plugin`, refresh the `claude-wp-builder` marketplace, update the plugin, then run `/reload-plugins` so the open session loads the new commands. Or from the prompt: `/plugin marketplace update claude-wp-builder`.
- **`--plugin-dir` clone:** `git pull` in the clone, then `/reload-plugins` in each open session.
- **Uninstall:** `/plugin uninstall claude-wp-builder@claude-wp-builder`, and `/plugin marketplace remove claude-wp-builder` if you added the marketplace. Your projects keep everything the plugin generated (theme, `.wp-create.json`, `demo/`); only the commands go away.

## Requirements

What each family of commands actually runs. Anything not listed needs nothing beyond Claude Code and a shell.

| Needs | Commands | Notes |
|-------|----------|-------|
| **WP-CLI** and **PHP** | `/wp-create`, `/wp-init`, `/wp-seed`, `/wp-section`, `/wp-page`, `/wp-cpt`, `/wp-polylang`, `/wp-update`, `/wp-debug`, `/wp-adopt`, `/wp-clone`, `/wp-anonymize`, `/wp-backup`, `/wp-restore`, `/wp-woo-setup`, `/wp-finalize`, `/wp-audit` | The commands read the wrapper from `.wp-create.json` (`wp_cli.wrapper`), so WP-CLI can sit behind Docker, DDEV, Lando or wp-env. Theme and plugin PHP keeps a 7.4 floor. |
| **Node.js** | every command that runs a `bin/*.mjs` tool (`wp-config.mjs`, `demo-verify.mjs`, `image-gen.mjs`, the audit tools) | `/wp-create` and the manifest gate call `wp-config.mjs`, so treat Node as required. `npx` reaches the network for `impeccable` in `/wp-demo-verify`. |
| **A Chrome or Chromium** plus `playwright-core` | `/wp-demo` (craft mode), `/wp-yolo` (craft), `/wp-demo-verify`, `/wp-responsive-check` (it delegates to `/wp-demo-verify`), browser tiers of `/wp-audit` | `bin/demo-verify.mjs --probe` answers whether the machine can render. Point `WP_BROWSER_CHROMIUM` at a browser already installed; the plugin never downloads one. A Playwright Firefox build (or `WP_BROWSER_FIREFOX`) adds a second-engine pass and is optional. |
| **ffmpeg** | `/wp-cinematic-encode` | `bin/wp-cinematic-encode.sh` stops with "ffmpeg not installed" when it is missing. |
| **Docker** | `/wp-create` with a Docker-based environment (its own Docker template, DDEV, Lando or wp-env), `/wp-debug` and `/wp-seed` against a container | Native Nginx, Apache or Caddy needs no Docker. |
| **A MariaDB or MySQL server** | `/wp-create` native environments | The Docker template, DDEV, Lando and wp-env bring their own. |
| **A MySQL/MariaDB client, the `php` CLI and one of ImageMagick, `cwebp` or PHP GD** | `/wp-robin` | See the command's own preflight for the full list. |
| **An image API key** | `/wp-demo` craft-mode generated images | `GEMINI_API_KEY` or `OPENAI_API_KEY` in the environment; image generation is optional and costs money on your key. |
| **`git`** | `/wp-adopt` publishing, `/wp-contribute` | |

Not derivable from the code, so not listed here: tested minimum versions of Node, WP-CLI, Chromium and WordPress.

## Quickstart

Five minutes, one page, from an empty folder to a theme that renders the demo.

```
/wp-create --path=/var/www/html/my-project   # local WordPress + .wp-create.json
cd /var/www/html/my-project
/wp-init path/to/mockup.html                 # scaffold theme, read project details from the demo
/wp-yolo demo/                               # whole demo to theme in one pass
/wp-finalize                                 # pre-delivery checklist
/wp-demo-verify http://my-project.test       # scroll-walk screenshots + critique
```

No mockup yet? Run `/wp-init`, then `/wp-demo` to generate one. Each step is optional
beyond `/wp-init` and `/wp-yolo`; see [docs/workflows.md](docs/workflows.md) for the other paths.

## Workflow

**Every path builds from a demo.** The demo is not a step in one recipe, it is the source
of truth the WordPress build transcribes: `/wp-init` reads it to learn the project,
`/wp-yolo` converts it page by page, `/wp-section --transcribe` copies its declared values,
and `/wp-seed` turns its files into WP Pages. There is no path that starts at WordPress.

### Setup (every path)

```
/wp-create --path=/var/www/html/my-project   # optional: local WordPress + .wp-create.json (needed later by /wp-seed)
/wp-init                                     # required: asks template (tailwind, the default | cinematic), fields plugin
                                             #           (scf, the default | acf), i18n strategy (polylang, the default | suffix).
                                             #           Press Enter through all three to take the defaults. Recorded in .claude/CLAUDE.md
/wp-context                                  # optional: reads docs/ (scope sheets, design PDF) → constraints + scope manifest.
                                             #           /wp-init runs it automatically when docs/ exists
```

If you already hold a mockup, pass it straight to `/wp-init` (next section) instead of
running it bare — it will read the project details out of the file rather than asking you.

### Get a demo (every path, before any WordPress work)

Three ways in. Pick the one that matches what you already have.

```
# 1. You already have a mockup (client HTML, a Figma export, anything)
/wp-init path/to/mockup.html    # copies it to demo/index.html, polishes it if it has no
                                # section delimiters, and reads the project name, industry,
                                # colours and fonts OUT of the demo instead of asking you

# 2. You have files already sitting in demo/
/wp-polish demo/index.html      # adds section delimiters, semantic HTML5, BEM classes.
                                # /wp-init also offers to adopt an existing demo/index.html

# 3. You have nothing yet
/wp-init                        # answer the project questions first, it writes .claude/CLAUDE.md
/wp-demo                        # then generate demo/index.html from a brief (needs that file)
/wp-cinematic-demo              # or the video-reel equivalent on the cinematic path
```

Order matters in one direction only: `/wp-demo` needs `.claude/CLAUDE.md`, so it runs
*after* `/wp-init`. Going the other way, when you already hold a mockup, hand it to
`/wp-init` directly and skip the interview.

A multi-page site is the same thing with more files: put every page in `demo/` and Path A
converts the folder in one pass.

### Path A — full demo folder in one pass

**Needs:** a `demo/` folder holding every page of the site, from the stage above. This is
the fastest path when a client sends you a complete multi-page HTML site.

```
/wp-yolo demo/                    # checkpoint after normalization, then hands-off
/wp-yolo demo/ --yolo             # no checkpoint
/wp-yolo demo/ --careful          # confirm each inner page
/wp-yolo demo/ --resume           # continue an interrupted build
```

A full run is thirty to fifty dispatches and the better part of an hour. `--resume`
picks up where an interrupted one stopped, reading the build ledger at
`demo/.yolo-progress.json`: it re-dispatches nothing it can prove is already on disk,
re-runs everything that measures the live site, and refuses if the manifest or a demo
page changed underneath it.

Normalizes every page, reconciles it against `docs/.scope-manifest.json` (IDX/plugin pages
become embed shells, out-of-scope pages are skipped), then drives `/wp-settings` → `/wp-cpt`
→ `/wp-header` → `/wp-footer` → `/wp-section --transcribe` per section → `/wp-seed` →
`/wp-finalize` → leftover sweep → `/wp-demo-verify`, and finishes with a demo-parity gate that
auto-fixes mechanical drift and blocks on anything it cannot fix. You run nothing else.

### Path B — step by step

**Needs:** `demo/index.html` from the stage above. Pick this when you want to review each
piece as it is built, or when the site is one page.

```
/wp-header                        # required
/wp-footer                        # required
/wp-section hero                  # required, once per demo section
/wp-section contact               # contact* names wire Contact Form 7 automatically
/wp-page blog|legal|404|search|generic|custom <name>|embed <name>   # optional
/wp-cpt team                      # optional; before any section that lists that type
/wp-settings "add a newsletter URL"   # optional
/wp-seed                          # fills pages, media, fields, menus (needs .wp-create.json)
```

`/wp-demo` picks craft or plain mode from the project's docs (`--craft`/`--plain` override it)
and records the answer as `demo mode` in `.wp-create.json`. Craft mode needs a browser
(`playwright-core` plus Chrome; `demo-verify.mjs --probe` checks both and `/wp-demo` stops on a
missing one), writes `demo/DESIGN.md` from the client docs, `npx designlang@12` and a vendored
catalogue of 64 real-brand DESIGN.md files, classifies the client's domain against a vendored
192-row table to constrain which section roles the composition plan may pick (never the tokens),
and inventories every image, SVG and font under `docs/` into `demo/BRIEF.md` with a role, used
or named with a reason. It builds every section from the plugin's composition library — every
composition's size-based breakpoints are `@container` queries against its own container rather
than the viewport, and its fluid ramps in `clamp()` read `cqi` and track that container too,
except for three: two hero headlines sized against the screen on purpose, and one
root `gap` that cannot be `cqi` because its own rule declares the container — and loops
on `npx -y impeccable@latest detect`, a seven-line critique rubric, and a `demo-verify.mjs` walk
(served over HTTP, not `file://`; `no-engine` and `container-noop` join `dead-scroll` as
blocking findings, `unobserved` and `external-module` stay advisory) for at most three rounds. A
build still failing at the cap writes `demo/FAILED.md` — every failing rubric line, every
outstanding finding, the round count reached — and `/wp-init`, `/wp-section` and `/wp-yolo`
refuse to build a theme from it. Plain mode is the existing single-file demo with no motion
contract, for an admin tool, intranet or catalogue. Nothing paid is involved.

### Path C — cinematic

`/wp-cinematic-init` → `/wp-cinematic-demo` → `/wp-cinematic-encode` per video →
`/wp-cinematic-scene` per scene → `/wp-cinematic-seed`. See [docs/cinematic-mode.md](docs/cinematic-mode.md).

### WooCommerce stores (optional, any path)

Pick a store profile when `/wp-create` asks for a plugin profile. There are three tiers:

| Profile | What the store does |
|---|---|
| `woo-catalog` | Products and prices, nothing purchasable: enquiry form, where-to-buy link or WhatsApp |
| `woo-store` | Sells: cart, block checkout, Stripe in test mode, shipping, tax, bot protection |
| `woo-full` | Everything in `woo-store`, plus abandoned cart, email marketing, reviews, search and filters, swatches, wishlist and product feeds |

`/wp-create` then runs `/wp-woo-setup`. It asks the store questions, records the answers as a
`store` block in `.wp-create.json`, shows a dry run, and applies it. That turns on HPOS and
creates the Terms page, shipping zones, tax rates and payment settings, which a WP-CLI install
otherwise leaves at WooCommerce's defaults. Run `/wp-woo-setup` again whenever you change the block.
A value the client has changed in WooCommerce since is kept and reported, never overwritten
unless you pass `--force`.

Every store also gets **`store-kit`**, a small plugin this repository ships into the site. It
provides catalog mode, and it reads the Stripe keys from `wp-config.php` constants, so no
database dump or clone carries a working key. `/wp-audit` reads the store tier, so a catalog is
never scored on a checkout it does not have.

Store profiles need native WP-CLI. On Docker, DDEV, Lando or wp-env, `/wp-create` and
`/wp-woo-setup` stop before installing anything.

### Finish (every path)

```
/wp-finalize                              # pre-delivery report (never fixes)
/wp-demo-verify http://localhost/site     # scroll-walks the live site, 9 viewports + Firefox, contact sheet
/wp-audit [--security --seo --a11y --performance --best-practices --geo] [--report-only]
/wp-polylang es en                        # only when i18n strategy is polylang
```

`/wp-responsive-check` still works: it is an alias that runs `/wp-demo-verify`.

### More on the demo

`/wp-polish` normalizes any HTML into a plugin-compatible demo: detects sections, adds
section delimiters, semantic HTML5 and BEM classes. It preserves an unpolished copy of the
source document at `demo/.prepolish/<source-filename>` and never overwrites a copy already there.
Run it on anything you drop into `demo/` yourself; `/wp-init` and `/wp-yolo` also run it for
you when a page arrives without delimiters, since nothing downstream can split a page without them.

`/wp-demo-verify demo/index.html` walks the demo by scrolling it and reports dead scroll,
overflow, cues that never reach full opacity and clipped copy, then hands back a contact
sheet to read. Worth running before the WordPress build, not only after.

### Generated images (optional)

A craft demo needs a photograph for the hero and feature slots. When `docs/` has no
suitable image, `/wp-demo` can generate one — but only if an API key is present in the
environment. **With no key set, nothing is asked and nothing is generated**, and the build
behaves exactly as it always has, so this is opt-in by doing nothing.

Two providers are supported. Set whichever you have:

| provider | variable | what `/wp-demo` offers |
|---|---|---|
| Google (nano banana) | `GEMINI_API_KEY` | `gemini-3.1-flash-image` |
| OpenAI (GPT Image 2.5) | `OPENAI_API_KEY` | `gpt-image-2.5-flare` (fast, cheap) or `gpt-image-2.5-sunburst` (higher quality) |

Those are what the command offers when it asks. Any other model in the same family —
`gemini-3.1-flash-lite-image`, `gemini-3-pro-image` — also works, but only if you write it
into `.wp-create.json` yourself as `"image provider": "google/<model>"`; the model string
is passed through to the API untouched.

Google is recommended, and not only on price: the compositions declare 4:5, 3:2 and 4:3
crops, which Google supports exactly. OpenAI offers three fixed sizes, so every one of
those crops is cropped again after you have paid for the pixels.

#### Where to put the key

The key must be in the environment **before Claude Code starts**. Pick one:

**Per project, and the tidiest.** Add an `env` block to `.claude/settings.local.json`
in your WordPress project — that file is personal and stays out of git (Claude Code adds
it to your global git excludes; if you created it by hand, add it to `.gitignore`
yourself):

```json
{
  "env": {
    "GEMINI_API_KEY": "your-key-here"
  }
}
```

**Per shell, for one session.** Export it, then start Claude Code from that same terminal:

```bash
export GEMINI_API_KEY="your-key-here"
claude
```

**Everywhere, always.** Put the same `export` line in `~/.zshrc` or `~/.bashrc`.

Two things that do **not** work, and one that is a mistake:

- **Exporting inside a running Claude Code session does nothing.** Each command runs in a
  fresh shell, so the variable is gone by the next one. Set it before you start.
- **`.wp-create.json` is not for the key.** It records *which provider* you chose
  (`"image provider": "google/gemini-3.1-flash-image"`), never the key itself.
- **Do not put the key in `.claude/settings.json`** (no `.local`). That file is meant to
  be committed and shared with the team.

#### What it costs, and what it does

`/wp-demo` shows a table before spending anything — one row per image, with the estimated
total — and asks once. That approval covers the whole plan; it does not ask per image. A
typical five-page build is around four images, roughly $0.40. **Those figures are
estimates**: Google publishes no per-image price, and OpenAI bills per token rather than
per image.

Re-runs are free. Each image is keyed by a hash of its prompt, aspect and model, so a
verify round or a second `/wp-demo` reuses what is on disk. Editing a prompt changes the
hash, so it regenerates rather than quietly serving the old picture.

If a slot should use a real client photograph instead, say so when the table is shown —
a real file always wins and is never regenerated.

Generated files land in `demo/assets/img/` beside a `.json` sidecar recording the model,
prompt and date, and are summarised in `demo/BRIEF.md`. Every Google image carries an
invisible SynthID watermark identifying it as AI-generated — worth knowing before these
ship to a client's production site.

`/wp-yolo` never generates images. It uses whatever is already in the demo folder, so the
one command that runs unattended cannot spend money.

### Client research (optional tiers, no key required)

`/wp-demo` researches the client's business before it builds: who they actually
are, what they actually say, and what their competitors' sites actually do. The
result is written to `demo/RESEARCH.md`, and six build steps cite it — the brief,
the design tokens, the industry classification, the composition plan, the image
prompts and the demo copy.

It works with no configuration at all. Two optional upgrades improve it:

| Tier | Needs | Adds |
|---|---|---|
| baseline | nothing | web search and page reading |
| Firecrawl | a Firecrawl MCP server, or `firecrawl_url` in `.wp-create.json` | reliable extraction from JavaScript-heavy sites |
| DataForSEO | a DataForSEO MCP server | real local competitor listings by category and location |

**No API key is ever requested, stored or written to disk.** Both upgrades carry
their own credentials in your MCP configuration; a self-hosted Firecrawl is
reached by URL alone.

Research never blocks a build. With no network it records that it found nothing,
and the demo is built exactly as it is today. To refresh it, delete
`demo/RESEARCH.md` and run `/wp-demo` again.

### Design library

The craft path queries `wp-design-library` over MCP when it is registered. The
default starts `@yojahny/wp-design-library@^1.0.0` with npx — a caret range, so a
library release reaches the plugin without an edit here. The npx call passes
`--allow-scripts=better-sqlite3`: npm 12 skips dependency install scripts by default,
and without that one the library's SQLite binding is never built. To use a hosted instance
instead, add the following server to your project's
`.mcp.json`, keep that file out of version control, and supply the token through
your MCP client's secret or environment-variable support when available:

    "wp-design-library": { "type": "http", "url": "https://library.<domain>/mcp",
      "headers": { "Authorization": "Bearer <token>" } }

The hosted instance at `https://wp-design-library.yojahny.dev` is a preview with a
single shared token. If you want to use it, contact me (yojahny55 on GitHub) for
access.

Without the server, `/wp-demo` writes `References: library unavailable` in
`demo/BRIEF.md` and builds from the in-repo compositions.

### Page references (optional)

[`inspo-mcp`](https://github.com/Nutlope/inspo) is a free, MIT-licensed archive of
832 production sites served over MCP. `/wp-demo` uses it for page-level direction —
macrostructure, section ordering, fold composition — in both craft and plain mode.
It is **not** registered by default. To use it, add this to your project's
`.mcp.json`:

    "inspo": { "command": "npx", "args": ["-y", "inspo-mcp@0.1.16", "serve"] }

The exact version is pinned to the release measured in `CLAUDE.md`, so new package
releases are adopted deliberately. Review their tool output and server instructions
before updating this pin; the third-party reference corpus remains a runtime dependency.

Four things it is never used for, enforced by `commands/wp-demo.md`: its colour
table never becomes theme tokens, its `get_reference_jsx` tool is never called
because it returns React, nothing from it reaches `/wp-yolo --transcribe`, and it
never chooses a motion device.

It is a third-party network dependency serving captures of other people's production
sites, credited to their authors with a takedown route. Treat it as reference, never
as material to copy. Its semantic ranking needs a `TOGETHER_API_KEY` we neither
supply nor ask for; without one its search is lexical only.

## Commands Reference

Full arguments, inputs and outputs per command: **[docs/commands.md](docs/commands.md)**.

| Command | Path | Required? | Description |
|---------|------|-----------|-------------|
| `/wp-create` | all | optional* | Local WordPress environment + `.wp-create.json` |
| `/wp-init` | all | required | Scaffold theme, record template / fields plugin / i18n choices |
| `/wp-context [docs]` | all | auto | Scope + constraints from `docs/` |
| `/wp-woo-setup [project-path] [--force]` | all | store profiles | Record the store — tier, address, currency, shipping, tax, Stripe in test mode — and bring WooCommerce in line with it; shows a dry run, re-runnable |
| `/wp-woo-launch [project-path] [--revert]` | all | store profiles | Take the store live on production — live keys and the store audit checked, a backup first, the host typed to confirm, coming soon off last; `--revert` puts coming soon back |
| `/wp-woo-verify [project-path] [--order]` | all | store profiles | Check the store from outside — setup has nothing to change, the pages answer, the shop lists products, a cart works; `--order` places a test order on a local store and deletes it |
| `/wp-yolo <folder>` | A | required | Whole demo folder → theme, seeded and verified |
| `/wp-demo [brief\|iterate]` | all | demo stage | Generate `demo/index.html` from a brief (after `/wp-init`) |
| `/wp-polish [path]` | all | demo stage | Normalize any HTML you already have into a demo |
| `/wp-tailwindify [path]` | A, B | auto | Demo CSS → Tailwind utilities (run by `/wp-init`, `/wp-yolo`) |
| `/wp-header` / `/wp-footer` | B | required | `header.php` / `footer.php` + settings fields |
| `/wp-section <name> [--hybrid]` | B, C | required per section | ACF fields + template part + CSS; `--hybrid` = trailing section after a cinematic reel |
| `/wp-page <type> [name]` | B | optional | blog, legal, 404, search, generic, custom, embed |
| `/wp-cpt <name>` | B | optional | Custom post type + fields + archive/single + seeder |
| `/wp-settings <text>` | B | optional | Extend the settings page |
| `/wp-favicon <image> [--force]` | all | optional | One image → favicon sizes, `favicon.ico`, `site.webmanifest`, WordPress Site Icon |
| `/wp-maintenance on\|off\|status` | all | optional | Close the site to visitors with a 503, editors keep working, stores included |
| `/wp-webp upload on\|off\|status` / `migrate` | all | optional | New PNG and JPEG uploads converted to WebP before their sizes are made, above a PSNR floor; an existing PNG library migrated in place |
| `/wp-seed [file]` | B | required for content | Pages, media, fields, menus from the demo |
| `/wp-finalize` | all | recommended | Pre-delivery checklist |
| `/wp-demo-verify <path-or-url> [--positions N] [--no-motion] [--baseline <file>]` | all | recommended | Scroll-walk a demo dir or live page, impeccable detector, screenshots per section and viewport, seven-line critique into demo/VERIFY.md |
| `/wp-responsive-check <url>` | all | recommended | Alias, dispatches `/wp-demo-verify` (5-viewport layout check is now one part of what it walks) |
| `/wp-audit [flags]` | all | optional | Security, SEO, a11y, performance, best practices, GEO |
| `/wp-polylang <src> <dst>` | all | polylang only | Translate the site through Polylang |
| `/wp-tailwind-migrate <theme>` | legacy | optional | Plain-CSS theme → Tailwind in place |
| `/wp-cinematic-init` | C | required | Cinematic scaffold — kit, theme, ACF scenes |
| `/wp-cinematic-demo` | C | recommended | Scroll-driven HTML demo for client approval |
| `/wp-cinematic-encode` | C | per video | ffmpeg — all-keyframe desktop MP4 + 9:16 mobile |
| `/wp-cinematic-scene` | C | per scene | Author one scene — replaces `/wp-section` on path C |
| `/wp-cinematic-seed` | C | required | Seed every scene from a manifest, idempotent |
| `/wp-status [project-path] [--json]` | utility | — | Read-only: where the project is (manifest, demo, build, audit) and which command runs next |
| `/wp-adopt [wp-root]` | utility | — | Register a site not built with `/wp-create` — read-only, so `/wp-audit`, `/wp-debug` and `/wp-clone` run on it |
| `/wp-debug [issue]` | utility | — | WP-CLI diagnostics and fixes |
| `/wp-clone --from --to` | utility | — | Clone a remote site locally (SSH, SQL dump + uploads, or a full-site archive + dump); payment gateways are disabled in the clone |
| `/wp-anonymize` | utility | — | Replace real people in a clone with deterministic fakes |
| `/wp-backup [wp-root] [--uploads] [--label] [--out]` | utility | — | Verified backup outside the project: database dump checked for its completion footer, optional uploads archive, sha256 sums in `backup.json`, folders 700 / files 600 |
| `/wp-restore <backup-dir> [wp-root] [--dry-run] [--yes] [--no-pre-restore]` | utility | — | Restore a `/wp-backup` folder: checksums first, DB name check, automatic pre-restore copy, site URL verified after |
| `/wp-update [wp-root] [--plugins] [--exclude] [--core-only]` | utility | — | Update core, plugins and themes behind a backup outside the docroot, run the migrations, report licence-blocked premium plugins as skipped, verify, and print the rollback |
| `/wp-deploy [project-path] --to=<env> [--only=<scope>] [--dry-run]` | all | optional | Ship a local site to staging or production — clone marks, customers and payment settings kept out of the plan, key pages measured before and after, the host typed to confirm; needs EnvSync to push |
| `/wp-robin [wp-root]` | utility | — | Runner for the `wp-robin` skill — install and configure Robin Image Optimizer, unstick the bulk queue, generate missing `.webp` |
| `/wp-s3 [wp-root] [--revert]` | utility | — | Runner for the `wp-s3` skill — install and configure S3 Uploads so WordPress writes its media to S3, or take the site back off it |
| `/wp-s3-media <upload\|download> [wp-root]` | utility | — | Runner for the `wp-s3` skill — move `wp-content/uploads` between the site and its bucket, with a transfer that verifies itself |
| `/wp-aos-animator [theme] [--report-only]` | utility | — | Runner for the `wp-aos-animator` skill — audit, install, enqueue, initialize and add AOS scroll animations across the templates |
| `/wp-contribute <new\|review\|check\|pr\|release>` | contributors | — | Work on the plugin itself — scaffold a command/agent/skill with its check and doc rows, audit a skill against the authoring best practices, verify the repo, open the PR |

\* Optional if WordPress is already running: without `.wp-create.json`, `/wp-seed` and `/wp-debug` fall back to a bare `wp` on PATH and the languages in `.claude/CLAUDE.md`. To audit, debug or clone into a site this plugin did not build, `/wp-adopt` registers it without changing it.
The `wp-robin`, `wp-aos-animator` and `wp-s3` skills are invoked through their runner
commands — `/wp-robin`, `/wp-aos-animator`, and `/wp-s3` with `/wp-s3-media`. The skills stay
`user-invocable: false` and keep owning the procedure; the commands only dispatch them.

## Architecture

### Skills (auto-invoked, encode best practices)

| Skill | Purpose |
|-------|---------|
| `wp-theme-standards` | WordPress legacy theme best practices (enqueueing, escaping, hooks, security) |
| `wp-bilingual` | i18n methodology using ACF `_suffix` pattern with transparent helpers |
| `wp-polylang` | Polylang multilingual methodology — one post per language, driven through the `pll_*` API. `/wp-init` asks which model a project uses; the answer is recorded as `i18n strategy` in its `.claude/CLAUDE.md` and every downstream command branches on it |
| `wp-css-system` | CSS design system: custom properties, BEM naming, scales. Read by the `wp-css` agent, which handles the plain-CSS parts of every section |
| `wp-tailwind-system` | Tailwind authoring conventions — the utility-first decision ladder and file layout (the default template) |
| `wp-demo` | Demo HTML creation methodology |
| `wp-demo-craft` | Reference-first design floor for premium demos: a client DESIGN.md, a composition library, a motion budget and a render-verified loop |
| `wp-research` | Client-business research method — identification, comparable competitors, reading a site for design signal, and the WebSearch/Firecrawl/DataForSEO ladder |
| `wp-responsive` | Mobile-first responsive patterns, fluid typography, touch targets |
| `wp-cli-patterns` | WP-CLI best practices for all agents (saves tokens vs PHP generation) |
| `wp-aos-animator` | AOS scroll animation installer for plain-mode themes — audits, enqueues, initializes, and adds animations across templates; stops on craft and cinematic themes. Run through `/wp-aos-animator` |
| `wp-robin` | Robin Image Optimizer fixer — installs, configures, unsticks bulk optimization, generates .webp files. Run through `/wp-robin` |
| `wp-s3` | WordPress media on S3 — installs and configures S3 Uploads, migrates the library with a transfer that verifies itself, and reverses the whole thing. Run through `/wp-s3` and `/wp-s3-media` |
| `wp-woocommerce` | WooCommerce store practice — the three store tiers and the plugins each installs (and the ones deliberately avoided, with reasons), the setup facts a WP-CLI install gets wrong, and the setup script `/wp-woo-setup` runs |
| `wp-environments` | Environment detection and the WP-CLI wrapper every command runs through |
| `wp-manifest-gate` | What each command does on every exit of the manifest validator, and the named exit-3 policy per command (stop, adopt-or-stop, bare-wp-fallback, ...) |
| `wp-audit-standards` | Audit criteria, severity definitions, report schema and quality thresholds for the `wp-audit-*` agents |
| `wp-audit-seo-standards` | Rank Math configuration reference, schema JSON-LD templates, meta patterns and SEO seeding commands |
| `wp-audit-ux-standards` | Usability criteria — the UX-NNN catalog, the page-level vs site-level split, the applicability rules that keep a score honest and the owner each fix belongs to |
| `wp-audit-geo-standards` | GEO and AI-agent-readiness reference — the ORA/is-agentic check catalog, applicability by site type, AI crawler allowlist, llms.txt/well-known specs, GEO citability rubric and WordPress implementation templates |
| `wp-audit-local-standards` | Local SEO audit reference — business-type and vertical detection, NAP consistency sources, LocalBusiness subtype selection, location-page quality gates and citation tiers, with the WordPress option and meta keys each check reads |
| `wp-audit-run` | The step detail of `/wp-audit` — one reference file per long step, read at that step so the command stays a short map |
| `wp-yolo-run` | The step detail of `/wp-yolo` — one reference file per long step, read at that step so the command stays a short map |
| `wp-demo-run` | The step detail of `/wp-demo` — one reference file per long step, read at that step so the command stays a short map |
| `wp-init-run` | The step detail of `/wp-init` — one reference file per long step, read at that step so the command stays a short map |
| `wp-seed-run` | The step detail of `/wp-seed` — one reference file per long phase, read at that phase so the command stays a short map |
| `wp-create-run` | The step detail of `/wp-create` — one reference file per long step, read at that step so the command stays a short map |
| `wp-finalize-run` | The check detail of `/wp-finalize` — one reference file per long check, read at that check so the command stays a short map |
| `wp-section-run` | The step detail of `/wp-section` — one reference file per long step, read at that step so the command stays a short map |
| `wp-clone-run` | The step detail of `/wp-clone` — one reference file per clone path and for the post-clone verification, read at that step so the command stays a short map |
| `wp-page-run` | The step detail of `/wp-page` — one reference file per long page type (blog, legal, 404, search, embed), read at that type so the command stays a short map |
| `wp-demo-verify-run` | The step detail of `/wp-demo-verify` — one reference file for the detector, the walk and the reading of findings, read at that step so the command stays a short map |
| `wp-header-run` | The step detail of `/wp-header` — one reference file for the wp-template prompt and one for the CSS routing, read at that step so the command stays a short map |
| `wp-tailwind-migrate-run` | The step detail of `/wp-tailwind-migrate` — one reference file for the author-mode dispatch and one for the verification, read at that step so the command stays a short map |
| `wp-tailwindify-run` | The step detail of `/wp-tailwindify` — one reference file for the agent dispatch and one for the verification, read at that step so the command stays a short map |
| `wp-contributing` | Contributing to this plugin — the layer rules, the grep-gate test style, and the PR and release rituals |

### Agents (specialized subagents dispatched by commands)

| Agent | Role |
|-------|------|
| `wp-template` | PHP/WordPress template specialist — generates template parts, pages, header, footer |
| `wp-css` | CSS design system specialist — BEM naming, custom properties, responsive |
| `wp-tailwind` | Tailwind specialist — demo conversion and section authoring on the `template=tailwind` path, replacing `wp-css` |
| `wp-js` | JavaScript behaviour specialist — ports a demo section's script into a guarded module of the theme bundle, wired into `index.js` and rebuilt (`/wp-section` Step 6.4) |
| `wp-acf` | ACF/SCF field architect — programmatic field definitions with bilingual support |
| `wp-cf7` | Contact Form 7 specialist — forms per language, branded mail templates, and the seeder that carries the form body |
| `wp-normalize` | Demo-folder analyzer — turns an arbitrary multi-page site into the canonical delimited demo plus a build manifest |
| `wp-context` | Project-docs analyzer — reads `docs/` and extracts constraints plus an actionable scope manifest |
| `wp-research` | Client-business researcher — finds the client's web presence and comparable competitors, writes `demo/RESEARCH.md` |
| `wp-cinematic` | Cinematic scroll specialist — scene fields, template parts and scroll-engine wiring for the `__cinematic__` starter |
| `wp-audit-security` · `wp-audit-seo` · `wp-audit-a11y` · `wp-audit-performance` · `wp-audit-practices` | The five `/wp-audit` judgment auditors — code scanning, structured data, WCAG 2.2 AA, Core Web Vitals, WordPress standards |
| `wp-audit-aios` · `wp-audit-rankmath` | The two audit installers — All-in-One WP Security (haiku, mechanical WP-CLI config) and Rank Math (sonnet, because schema conflicts, title quality and the Polylang route are judgment) |
| `wp-audit-yoast` | The audit configurator for a site that already runs Yoast SEO — sets its options and per-post meta by WP-CLI, installs nothing and never offers Rank Math |
| `wp-audit-geo` | GEO / AI-agent-readiness auditor — maps the ORA check catalog to GEO codes, parses the rendered DOM and runs the is-agentic scan |
| `wp-audit-ux` | Usability auditor — forms, navigation, links followed rather than inferred, hover and active states, rendered line length per breakpoint, logo and typography consistency across pages |
| `wp-audit-store` | Store auditor (WooCommerce sites only) — setup drift, store pages, shop and cart from outside, policy pages, email sender, shipping, tax, product data, failed scheduled actions, order-table sync, launch state |
| `wp-agentic-surfaces` | Agentic-surfaces fixer — emits the theme's `inc/agentic.php` (llms.txt, ARD catalog, agent-skills index, markdown negotiation, Link headers, agent-friendly 404, JSON-LD breadth), seeds trust anchors and writes the robots AI policy |

### Starter Theme

`/wp-init` copies one of two starters from `starter-theme/`:

| Starter | Path | What it is |
|---------|------|------------|
| `__tailwind__` | A, B (default) | Tailwind CSS 4 built with `@wordpress/scripts` (`npm run build` / `start` / `preview`), BEM blocks for sections. `--template=basic` survives only as an alias for it |
| `__cinematic__` | C | The scroll-driven video reel — scene fields, scene renderer, cinematic loader, seed script. PHP 8.0 floor |

Both carry:

- **i18n layer** — `inc/i18n.php`, the single seam templates call through (`prefix_get_field()` and friends, never raw `get_field()`). The theme ships the suffix model; the Polylang versions live in `starter-theme/_i18n-variants/` and `/wp-init` copies the matching one over it, so switching model changes no template
- **Security baseline** — `inc/security.php`
- **Performance** — `inc/performance.php`
- **ACF auto-loader** — `fields/*.php` files loaded automatically via `acf/init` hook

The Tailwind starter adds:

- **Settings page** — Tabs: General, Header, Footer, Contact, Address, Social, Legal, Designer, plus Spanish Translations when `es` is a configured language
- **Templates** — `404`, `archive`, `search`, `single`, `page`, plus a nav walker, template tags and CF7 helpers
- **JS** — `motion.js`, accordion, tabs and directory filter, bundled from `assets/js/src/`

Placeholder tokens (`__starter__`, `__STARTER__`, `__STARTER_NAME__`) are replaced with the project name/slug during init.

### Scripts (`bin/`)

Commands run these and read the exit code. Several are gates, not helpers.

| Script | What it does |
|--------|--------------|
| `wp-config.mjs` | The single definition of a valid `.wp-create.json`; every command that reads the manifest calls `validate` first. Subcommands: `validate`, `migrate`, `render-context`, `get`, `set`, `validate-profile`, `adopt`, `drift`, `refresh` |
| `wp-env-setup.sh` | System-level setup behind `/wp-create` — vhosts, SSL, hosts entries. `doctor --domain=` reads them back and says why a local site does not open |
| `demo-verify.mjs` | The browser walk behind `/wp-demo-verify` and craft mode's probe — Chromium plus an existing Firefox |
| `css-contour-lint.mjs` | Static companion to `demo-verify.mjs` — CSS that renders differently across engines |
| `css-leak-check.mjs` | Static check of a theme's component CSS sources: a class rule that reaches another page, or a scoped base that outranks its own modifiers |
| `composition-preview.mjs` · `composition-gate.sh` | Render and gate the craft composition library |
| `image-gen.mjs` | Fills a craft demo's image slots from a client file or a generation API, cached so a plate is never billed twice |
| `tailwindify-parity.mjs` | Computed-style comparison proving a Tailwind conversion lost no declaration |
| `tailwind-native-check.sh` · `tailwind-rebuild.sh` | Validate a theme against the Tailwind-native convention; recompile its CSS after agents write new classes |
| `theme-template-check.mjs` | ABSPATH, compiled-class, widget-script and PHP-trap gate behind `/wp-finalize` and the practices audit |
| `audit-report.mjs` | Renders an audit run into the dated `.md` + `.html` deliverable, with an optional Scope and coverage section (`notes`, `--notes`) |
| `audit-runbook.mjs` | Renders `/wp-audit`'s replay record as an ordered production runbook: pre-deploy checks, code, wp-config, WP-CLI with a production `--url`, nginx and Apache server rules marked not applied, post-deploy, verification curls |
| `audit-suite.sh` | Scaffolds and runs the Tier 3 browser suite (`/wp-audit --suite`) |
| `prod-gate.sh` | Sends an audit's commands to a production host one at a time and paced, and stops them all at the first block; `--report` sums what was sent, refused and waited for, per host |
| `head-sweep.mjs` | The SEO audit's head sweep — title, description, duplicates, H1 and breadcrumb of every sitemap URL as served, at most 4 requests in flight |
| `link-sweep.mjs` | The audits' link sweep — at most 4 requests in flight, sampling, clone-origin and CDN-challenge rules built in; `--report-redirects` lists every redirect chain and flags loops, `https` to `http` hops, temporary redirects and dead targets |
| `canary.mjs` | `/wp-update` Step 8 and `/wp-deploy`: snapshots a live site's key pages before a push to staging or production and flags what broke after it |
| `deploy.mjs` | `/wp-deploy`'s gate and record: refuses a push that carries what a clone changed to protect production, applies only the plan it checked |
| `h2-proxy.mjs` | HTTP/2 + TLS + brotli proxy (runtime self-signed cert, HTML cache) in front of a local HTTP site, so Lighthouse on a clone resembles production |
| `editor-palette.mjs` | Writes the `@theme` colours to `inc/editor-palette.php`, the palette the block editor offers; `--check` fails when it is out of date |
| `contrast-propose.mjs` | Nearest compliant shade per failing colour pair, ratio before/after, affected texts and pages: the palette proposal for client approval |
| `ux-probe.mjs` | The usability audit's page harness — one browser launch per run, built-in DOM probes, a 3-launch / 15-minute budget enforced in code |
| `focus-probe.mjs` | The accessibility audit's focus check — focuses every visible form field and lists the rings that appear on it, on the boxes around it and on their siblings; two is a finding |
| `style-diff.mjs` | Before/after visual regression by computed style — per-element snapshots at desktop and mobile, a diff with pixel tolerance, and a two-baseline noise filter for carousels and animations |
| `decision-sheet.mjs` | The page that asks for `design_impact` approvals — before/after pictures at desktop and mobile, measured values, choice buttons and a copy-answers box; `--parse` reads the pasted answers back as JSON |
| `geo-scan.sh` | Live is-agentic report for `--geo`; `--start` scans a host that has no report yet |
| `wp-cinematic-encode.sh` | ffmpeg wrapper behind `/wp-cinematic-encode` |
| `doc-sync-check.sh` | Fails when a command lacks a row here or in `docs/commands.md`, when a skill or agent lacks a row here, or when `commands/`, `agents/`, `skills/`, `starter-theme/` or `bin/` changed without a CHANGELOG entry |
| `store-kit-sync.sh` | Copies the bundled `plugins/store-kit` (or `plugins/store-polylang`, the Polylang and WooCommerce bridge) into a site when it has none or an older one; never downgrades |
| `design-md-index.sh` · `domains-import.sh` | Rebuild vendored reference indexes |

`bin/lib/` holds what they share.

## Conventions

### Field Naming

| Pattern | Example |
|---------|---------|
| Field names | `<section>_<element>` → `hero_title` |
| Repeaters | `<section>_<plural>` → `services_cards` |
| Subfields | `<element>` (no prefix) → `title`, `icon` |
| Field keys | `field_<section>_<element>` → `field_hero_title` |
| Group keys | `group_<section>` → `group_hero` |
| Bilingual | Append `_<lang>` → `hero_title_es` |

### CSS

On the Tailwind starter (the default), utilities go in the markup, tokens live in the
`@theme` block, and `@apply` is used only where the `wp-tailwind-system` decision ladder
allows it. Section blocks still follow these rules:

- Custom properties for all design tokens (never hardcode)
- BEM naming: `.block__element--modifier`
- Mobile-first: base styles for mobile, `min-width` media queries for larger
- Section delimiters: `/* ============ Section: Hero ============ */`

### Templates

- Always use `prefix_get_field()`, never raw `get_field()`
- Fallback pattern: `$value = prefix_get_field('field') ?: 'Default';`
- All output escaped: `esc_html()`, `esc_url()`, `esc_attr()`

## Local Development

The `/wp-create` command supports multiple environment types:

| Environment | How |
|-------------|-----|
| **Docker** (default) | Ships docker-compose template with WordPress, Nginx/Apache, MariaDB, phpMyAdmin, Mailpit |
| **DDEV** | Generates `.ddev/config.yaml` |
| **Lando** | Generates `.lando.yml` |
| **wp-env** | Generates `.wp-env.json` |
| **Native Nginx** | Generates vhost + SSL cert + hosts entry |
| **Native Apache** | Generates vhost + SSL cert + hosts entry |
| **Native Caddy** | Generates Caddyfile (auto-SSL) |

**Plugin profiles** install common plugins in one WP-CLI call:
- `starter` — SCF, Rank Math SEO, WP Fastest Cache
- `full` — SCF, Rank Math SEO, WP Super Cache, All-in-One WP Security, CF7, WP Mail SMTP, Redirection, Site Kit
- `woo-catalog`, `woo-store`, `woo-full` — the three store tiers: WooCommerce and the bundled `store-kit`, plus each tier's plugins; `/wp-create` then runs `/wp-woo-setup` (see `skills/wp-woocommerce/references/plugins.md` for every pick and every plugin avoided)
- Custom profiles from `.wp-profiles/` or `~/.wp-profiles/`

**Project manifest** (`.wp-create.json`) stores all config and is read by all commands/agents for WP-CLI wrapper, language config, and environment type.

## Audit & Quality

The `/wp-audit` command runs a comprehensive audit across 8 categories (the store one only on a WooCommerce site) and offers to auto-fix issues.

### Categories

| Flag | Category | Plugin Integration |
|------|----------|--------------------|
| `--security` | Security hardening, code scanning | All-in-One WP Security |
| `--seo` | SEO optimization, schema, meta data | Rank Math SEO |
| `--a11y` | WCAG 2.2 AA accessibility | — |
| `--performance` | Core Web Vitals, caching, assets | — |
| `--best-practices` | WordPress coding standards | — |
| `--geo` | GEO / AI-agent readiness, ORA-scored | is-agentic live scan |
| `--usability` | Forms, navigation, links, feedback, legibility, identity | — |
| `--store` | Whether a WooCommerce store can sell and is launched (`STORE-NNN`); `N/A` without WooCommerce | `bin/woo-verify.mjs` |

`--geo` scores how discoverable, accessible and usable a site is to AI agents and generative
engines, following the four ORA layers (Discovery, Access, Usability, Payments). It detects the
site type first and gates each check on it, so merchant payments and SaaS API surfaces report
`N/A` rather than fail. The live score comes from the public is-agentic report `bin/geo-scan.sh`
fetches; without a reachable public URL the scan skips and the runtime codes report `N/A`.
`/wp-yolo` runs `/wp-audit --all --geo` and the same scan automatically in its finish phase.

### Three-Tier Audit

- **Tier 1 (always):** Code analysis via file scanning
- **Tier 2 (with WP-CLI):** Runtime checks, plugin configuration
- **Tier 3 (with a browser tool, or `--suite`):** Lighthouse-style browser audits and Core Web Vitals

Most of `--usability` is page-level, so `--pages` fixes which URLs are measured; without a
page list those criteria report `UNMEASURED` rather than passing.

### The deliverable

`--report md|html|both` writes the run to `.wp-audit/informe-<date>.md` and
`informe-<date>.html` — one self-contained file that opens with a double click, forwards as
an attachment and prints to PDF. It is written before the fix phase, so the dated report is
the baseline the next audit is measured against. Each later report opens with resolved /
new / still failing, compared by finding identity rather than by count.

Every row of its plan names who applies it: `code` travels with the commit, `setting` is a
database or server change that does **not** and has to be repeated on staging and
production, `content` needs a person to write a text, `manual` needs judgment or an
external tool. `--report-lang en|es` picks the language the client reads it in.

A report-only run always writes the `.md` + `.html` pair, even without `--report`. When
`--report-only` is absent, `/wp-audit` asks whether to fix or only report before it runs
anything.

### Findings and load limits

- **Findings carry identity.** Each one is keyed by check id + resource in
  `.wp-audit-findings.json`, next to `.wp-create.json`. A finding is marked `resolved` only
  when its check ran again and measured it; a check that did not run reports `unmeasured`.
- **Link sweeps are bounded.** `bin/link-sweep.mjs` keeps at most 4 requests in flight,
  samples term archives, never requests a clone's origin unless confirmed, and reports a CDN
  bot challenge as `UNMEASURED` rather than broken. Internal links are resolved against the
  database first.
- **The usability audit runs on a budget.** `bin/ux-probe.mjs` opens every page once per
  viewport in one browser launch; a fourth launch or a run past 15 minutes stops it, and the
  report says `complete: false`.
- **WooCommerce stores get their own checks** — product SEO, paid downloads reachable
  without a purchase, gateway credentials stored at rest, and a page cache that serves one
  visitor's currency to everyone.

### Usage

```bash
/wp-audit                    # Run all categories
/wp-audit --security --seo   # Run specific categories
/wp-audit --report-only      # Report without fixing (writes the .md + .html deliverable)
/wp-audit --report both --report-lang es   # Also write the dated client report
/wp-audit --suite --host https://example.com  # Measure in a real browser, unattended
/wp-audit --usability --pages auto         # Audit the pages a person actually uses
/wp-audit --security-level maximum  # Set AIOS security level
```

### Optional Dependencies

- [Rank Math SEO](https://wordpress.org/plugins/seo-by-rank-math/) — auto-installed for SEO audits
- [All-in-One WP Security](https://wordpress.org/plugins/all-in-one-wp-security-and-firewall/) — auto-installed for security audits
- A browser automation tool (Playwright MCP, Chrome DevTools MCP or Claude in Chrome) — enables Tier 3 Core Web Vitals measurement

## Tech Stack

- **WordPress** legacy theme (no blocks, no FSE)
- **ACF/SCF** for custom fields (programmatic, one file per section)
- **Tailwind CSS 4** starter (`@wordpress/scripts` build, BEM blocks for sections); an existing plain-CSS theme converts with `/wp-tailwind-migrate`
- **Vanilla JS** (no frameworks); the cinematic starter adds the `cinematic-scroll-kit` scroll engine
- **Bilingual** via Polylang (default — real `/es/` URLs, hreflang, per-language meta) or field suffixes (opt-in at `/wp-init`, no SEO value for the second language)

## External Dependencies

The `/wp-demo` command works best with these skills installed. All other commands work independently.

| Skill | Repository | Install |
|-------|-----------|---------|
| `frontend-design` | [anthropics/claude-code](https://github.com/anthropics/claude-code/tree/main/plugins) | `/plugin install frontend-design@anthropics-claude-code` |
| `ui-ux-pro-max` | [nextlevelbuilder/ui-ux-pro-max-skill](https://github.com/nextlevelbuilder/ui-ux-pro-max-skill) | `/plugin marketplace add nextlevelbuilder/ui-ux-pro-max-skill` |

## Troubleshooting

Failure modes the commands already report, and what to do about each.

| You see | Cause | Fix |
|---------|-------|-----|
| A craft `/wp-demo` or `/wp-yolo` stops at the browser gate; `demo-verify.mjs --probe` exits 2 | No `playwright-core` or no Chrome/Chromium found | Say yes to `npm i -D playwright-core` in the project root, and set `WP_BROWSER_CHROMIUM` to an installed Chrome or Chromium. The plugin never downloads a browser and never falls back to plain mode for craft. |
| A command stops with exit 3 and "no .wp-create.json" | The project was not created by `/wp-create`. Not every command halts on a missing manifest: each has a policy (stop, offer to adopt, fall back to bare WP-CLI, scaffold) listed in `skills/wp-manifest-gate/SKILL.md`. | Run `/wp-create`, or `/wp-adopt` for an existing site. |
| You do not know which part of the project setup is off | — | Run `node "${CLAUDE_PLUGIN_ROOT}/bin/wp-config.mjs" doctor <project>`: it checks the manifest, the generated context block, drift, `.gitignore` and leftover locks in one read-only call, and names the fix for each. |
| `wp-config.mjs validate` exits 1 | The manifest is invalid, or the generated context block disagrees with it | Read the message; fix the field it names. |
| `wp-config.mjs validate` exits 2 | An older manifest that can migrate | Run `node "${CLAUDE_PLUGIN_ROOT}/bin/wp-config.mjs" migrate <project>`, then rerun. |
| `wp-config.mjs drift` exits 4 | The manifest no longer describes the site WP-CLI talks to (for example a database restored over a blank scaffold) | Each `drift:` line names a disagreement; correct the manifest or the site. |
| `Language 'es' not available` from WP-CLI | A bare language code was used | Use the full locale, such as `es_ES`. |
| `ffmpeg not installed` | `/wp-cinematic-encode` cannot find ffmpeg | Install ffmpeg. |
| Store profiles refuse to run | They need native WP-CLI | Use a native environment, or run the store step outside the container wrapper. |
| New commands do not appear after an update | The session still holds the old plugin | `/reload-plugins`. |

Every documented limit that is deliberate rather than a bug is in [docs/known-ceilings.md](docs/known-ceilings.md).

## Roadmap

See [BACKLOG.md](BACKLOG.md) for the full product backlog. Key areas of active development:

- **WooCommerce stores, after the foundation** — theme integration (the enquiry form and
  WhatsApp button render in the theme), store demo pages, product seeding and a store verify step,
  a store audit, launch step and Polylang bridge, then subscriptions and bookings
- Visual regression between a demo and the theme built from it — screenshot baselines exist today for the motion fixtures only
- An end-to-end run of a generated site in CI, and a corpus of broken sites with expected audit findings
- JavaScript specialist agent for sliders, animations, and interactivity

Recently shipped:

- ✓ WooCommerce store foundation — store profiles, `/wp-woo-setup`, the bundled `store-kit` plugin and a store-aware audit (v1.29.0)
- ✓ Usability audit with its own page harness, and audits that stay under a production WAF's limits (v1.29.0)
- ✓ Multi-page demos (`/wp-yolo`), custom post types (`/wp-cpt`), the Tailwind starter (v1.4.0) and the cinematic starter (v1.5.0)

## Testing

Each check in `tests/checks/` is a standalone bash script that prints `PASS` or exits
non-zero. Most assert that a command, agent or skill still states its contract; a few drive
a real browser or a disposable WordPress.

```bash
bash tests/run.sh   # all checks in parallel; a skipped check is counted apart from a pass
```

CI runs every check on each pull request, plus `node --check`, `php -l` at the PHP floors
(7.4, and 8.0 for the cinematic starter) and `bin/doc-sync-check.sh`. A maintainer can
comment `/autofix` on a PR to have the open OpenCodeReview findings fixed and re-verified.
Details in [CONTRIBUTING.md](CONTRIBUTING.md).

## Contributing

We welcome contributions from everyone. Whether you found a bug while building a real site, want to improve an agent, or have an idea for a new command — we'd love your help.

See [CONTRIBUTING.md](CONTRIBUTING.md) for:
- How to report bugs and suggest improvements
- Development setup and project structure
- Pull request guidelines and review process
- AI-assisted contribution policy

## Support

If this plugin saves you time building WordPress sites, give it a star — it helps others find it.

[![GitHub stars](https://img.shields.io/github/stars/yojahny55/claude-wp-builder?style=social)](https://github.com/yojahny55/claude-wp-builder)

<!-- Uncomment when the repo has 10+ stars for a meaningful chart:
## Star History
[![Star History Chart](https://api.star-history.com/svg?repos=yojahny55/claude-wp-builder&type=Date)](https://star-history.com/#yojahny55/claude-wp-builder&Date)
-->

## License

[MIT](LICENSE) - Yojahny

---

<div align="center">

Built with [Claude Code](https://docs.anthropic.com/en/docs/claude-code)

</div>
