---
description: Update WordPress core, plugins and themes safely — backup first, migrations, premium-license skips, verification and a rollback recipe
allowed-tools: Read, Write, Bash, Grep, Glob, AskUserQuestion
argument-hint: "[wp-root] [--plugins=a,b] [--exclude=a,b] [--core-only] [--yes]"
---

# WP Update — Backed-up, Verified Updates

Update core, plugins and themes of one WordPress root in a fixed order: **preflight, backup,
update, migrate, verify, report**. Nothing is updated before the backup exists and nothing is
reported as done before the verification ran. It works on a production root and on a local
clone; the clone gets extra checks (Step 6), production gets a confirmation gate (Step 0.3).

## Step 0: Parse Arguments and Resolve the Target

### 0.1 Arguments

| Argument | Description |
|---|---|
| `<wp-root>` | WordPress root (directory with `wp-config.php`). Default: the project root from `.wp-create.json`, else the working directory |
| `--plugins=a,b` | Update only these plugin slugs |
| `--exclude=a,b` | Update everything available except these slugs |
| `--core-only` | Update core only |
| `--yes` | Skip the "which updates" question (the backup and the production gate still run) |

### 0.2 Project context

**First: validate the project configuration.**

`${PROJECT_PATH}` is not an environment variable the way `${CLAUDE_PLUGIN_ROOT}` beside it is: it is the WordPress project root, the directory holding `.wp-create.json`, and you substitute the real path yourself — the one the user named, or the working directory when they named none — because an empty argument makes the validator print its usage line and exit `1`, which the table below then reads as "stop and report". The path travels as a positional argument, never inside the `-c` string: write it in single quotes, and a path that holds a single quote gets each one written as `'\''`.

```bash
bash -c 'node "${1}/bin/wp-config.mjs" validate "${2}"' _ "${CLAUDE_PLUGIN_ROOT}" '${PROJECT_PATH}'
```

| Exit | Meaning | Do |
|---|---|---|
| `0` | valid | continue |
| `1` | invalid, or the generated context block disagrees with the manifest | stop and report the message verbatim |
| `2` | an older manifest can migrate | run `wp-config.mjs migrate '${PROJECT_PATH}'`, then continue |
| `3` | no manifest | this project was not created by `/wp-create`; stop and say so |

On exit 2, run the migration before continuing.

**Exit `3` policy:** `bare-wp-fallback`, defined in `${CLAUDE_PLUGIN_ROOT}/skills/wp-manifest-gate/SKILL.md`. Read it when the validator exits `3`.

Read the WP-CLI wrapper from `.wp-create.json` (`wp_cli.wrapper`), else use
`wp --path=<wp-root>`; call it `$WP` below.

### 0.3 Clone or production

When `.wp-create.json` has `environments`, the role decides: read
`bash -c 'node "${1}/bin/wp-config.mjs" get "${2}" environments' _ "${CLAUDE_PLUGIN_ROOT}" '${PROJECT_PATH}'` and treat
the root as **production** when an entry with `role: "prod"` has the same host as `wordpress.url`
(scheme and `www.` ignored), and as a **local clone** when it matches a `role: "local"` entry.
Without `environments` (or when no entry matches), fall back to the URL rule below.

Treat the root as a **local clone** when `.wp-create.json` has `project.source: "restore"` or
`wordpress.url_origin`, or `wordpress.url` is a non-public host (`localhost`, `*.local`,
`*.local.com`, `*.test`, private ranges) — the same rule `/wp-audit` uses. Otherwise it is
**production**: say so, recommend a maintenance window, and ask for explicit confirmation with
`AskUserQuestion` (`[A] Update now` / `[B] Stop`) before Step 2. `--yes` never skips this gate.

## Step 1: Preflight

1. WP-CLI must boot: `$WP core version`. If it fails with a drop-in error (object cache,
   advanced-cache), retry with `--skip-plugins --skip-themes` for the read-only listing and tell
   the user which drop-in is blocking; do not rename drop-ins without asking.
1b. **Git tree.** When the root is a git repository, run `git status --short | head -20` before
   the backup. Changes this run did not make belong to someone else or to an earlier session:
   show them and ask for confirmation before continuing; never stash, reset or commit them.
   Commits made by this command are by path (`git add <paths>`, never `git add -A`). Before
   committing, if `git status` shows more than 50 deleted files, stop and report it instead.
   At the end, Step 7 prints how many commits are unreviewed. Details: *Git hygiene for any
   phase that edits* in `skills/wp-audit-run/references/fix.md`.
1c. **Can the web server write?** A root copied or rsynced from elsewhere often keeps a POSIX
   ACL mask of `r-x` on `wp-content` and its subfolders, which cancels the `rwx` entry of the web
   server group: wp-admin updates then fail with "some files could not be copied" and the
   translation folders turn read-only. Run `getfacl -p <wp-root>/wp-content/{plugins,themes,languages,uploads} | grep ^mask`
   (skip where `getfacl` does not exist). Report any `r-x` mask and offer
   `setfacl -R -m m::rwx <dir>` for the folders that need it; do not apply it silently. Also look for a
   leftover `<wp-root>/.maintenance` from an interrupted admin update: when it is there the
   front end answers with the maintenance page, so report it and remove it only after confirming
   no update is running.
2. Record the start marks used by Step 5: the byte size of `wp-content/debug.log`
   (`stat -c %s`, 0 if absent) and the time. On a clone also record the enabled WooCommerce
   gateways and the active plugin list, for Step 6.
   When the site had performance work (see Step 5, item 3), also count the render-blocking scripts in
   the home page `<head>` now, for the same comparison afterwards:

   ```bash
   curl -s --max-time 30 <home-url> | sed -n '/<head/,/<\/head>/p' | grep -oE '<script\b[^>]*\bsrc=[^>]*>' | grep -vEc '\b(defer|async)\b|type="module"'
   ```

   If the repo has the shopper-flow regression suite (`.wp-audit/suite/`, see
   `${CLAUDE_PLUGIN_ROOT}/skills/wp-audit-run/references/browser-suite.md`), take its baseline
   now on a clone: `REGRESSION_LABEL=before npm run test:regression`.
   **Live gateway keys stop a clone here, before anything is updated.** On a clone, check
   `$WP option list --search='woocommerce_*_settings' --field=option_value | grep -cE '(sk|rk|pk)_live_'`;
   a count above zero means the update would run against a payment account that can charge
   real customers. Print only the count: never the matching lines, since a live key must not
   reach the transcript. Report "N options hold live keys", not the keys.
   Report it and ask (`AskUserQuestion`) whether to disable the gateway first; do not go on
   without an answer.
3. List what is available:

```bash
$WP core check-update
$WP plugin list --update=available --fields=name,title,version,update_version --format=table
$WP theme list --update=available --fields=name,version,update_version,status --format=table
```

3b. **Updates held back by core.** WordPress does not offer a plugin version whose
   `Requires at least` is newer than the installed core, so `--update=available` hides it: the
   plugin reads `none` until core moves. The Step 1 lists are taken before core is updated, so
   they never include it, and the plugin pass in Step 3 would miss it. Ask the plugin directory for the latest version of every plugin
   with no update listed, and keep the ones that are newer than the installed version:

   ```bash
   $WP plugin list --update=none --fields=name,version --format=csv | python3 -c '
   import sys, csv, json, urllib.request
   def v(s):
       p = [int(x) if x.isdigit() else 0 for x in s.replace("-", ".").split(".")]
       while p and p[-1] == 0: p.pop()
       return p
   for r in csv.DictReader(sys.stdin):
       try:
           d = json.load(urllib.request.urlopen("https://api.wordpress.org/plugins/info/1.0/%s.json" % r["name"], timeout=15))
       except Exception:
           continue
       if isinstance(d, dict) and d.get("version") and v(d["version"]) > v(r["version"]):
           print(r["name"], r["version"], "->", d["version"], "requires WP", d.get("requires"), "PHP", d.get("requires_php"))
   '
   ```

   Each line is a plugin **waiting for core** (or for PHP, when `requires_php` is above the
   site's PHP). Plugins that are not in the directory print nothing. A private plugin that
   shares its slug with a directory plugin gives a false line: check its `Plugin URI` before
   counting it.

4. Show the three tables, plus the *waiting for core* list from 3b with the core version each
   one needs. Mark each theme that is the **parent of an active child theme**
   (the one whose `status` is `parent` in `$WP theme list --fields=name,status --format=csv`;
   WP-CLI has no `parent` field and `--fields=name,parent` stops with `Invalid field: parent`)
   as *held*: a commercial or customized
   parent is never updated without a separate question, because the child's overrides can break
   on a new parent. Ask which to update (`AskUserQuestion`: all / all except a list / only a
   list / core only), honouring the flags. If nothing is available, report that and stop.
   **Never drop an item from the approved set on your own.** An answer of "update everything"
   covers major-version jumps too: flag the risky ones (a new major version, a plugin marked
   "not tested" with the target core) in the table before asking, but once the user has said
   all, update them or report the technical reason they could not be updated. Skipping a plugin
   because it looks risky is the user's call, not the run's. The one exception is a *held*
   parent theme: it is a separate question, an "all" answer does not cover it unless the user
   names it, and it is reported as held, not dropped silently.

## Step 2: Backup

Back up **before** any update, into a dated folder **outside the docroot** (default
`~/wp-update-backups/<site-slug>-<UTC timestamp>-pre-update/`). Never write it under the WordPress root.

```bash
B=$(bash "${CLAUDE_PLUGIN_ROOT}/bin/wp-backup.sh" '<wp-root>' --wrapper "$WP" --out ~/wp-update-backups --label pre-update) || exit 1
[ -d "$B" ] || exit 1
tar -czf "$B/plugins.tar.gz" -C <wp-root>/wp-content plugins
tar -czf "$B/core.tar.gz" --exclude=wp-config.php -C <wp-root> wp-admin wp-includes $(cd <wp-root> && find . -maxdepth 1 -name '*.php' ! -name wp-config.php -printf '%f\n')
```

`bin/wp-backup.sh` runs `wp db export` and writes `db.sql` (verified: non-empty, ends with the dump's `Dump completed`
footer, renamed into place only when complete) and `backup.json` with sha256 sums into
that folder, mode 700, and refuses a destination under the
WordPress root. Exit `1` or `2` from it means there is no backup: stop. The tarballs below sit
in the same folder. `/wp-restore "$B"` restores the database from it. If the backup fails, stop:
no update runs without one. `--wrapper "$WP"` hands over the wrapper this command already
resolved, so the backup also works when the project has no manifest (the bare-`wp` fallback).

List the root files with `find`, never `ls`: an aliased `ls --color` writes escape codes into the
names and `tar` stops with `Cannot stat`, leaving a core archive without its root files.
`tar --exclude` must come **before** the operands (the file and directory names) or it has no
effect; the second pattern above also leaves `wp-config.php` out of the operand list so a
credentials file is not copied into the backup. Add `themes.tar.gz` when themes will be updated.
Verify each artifact is non-empty (`test -s`) and `gzip -t` / `tar -tzf` reads it; if any check
fails, stop. Uploads are not backed up here (updates do not touch them); say so in the report.

## Step 3: Update

Core, then plugins, then themes, each only if approved. Capture CSV so each item has a status.

```bash
$WP core update
$WP core update-db
$WP plugin update <slug> [<slug>...] --format=csv > "$B/plugin-update.csv"
$WP theme update <slug> [<slug>...] --format=csv > "$B/theme-update.csv"
```

Run the three as separate commands, never chained with `&&`: a core failure must not skip the
plugins, and each result is read on its own. Run `core update-db` only when `core update`
reported success (or the version changed); after a failed core update, skip it and record why.

**Long runs over SSH.** A remote WP-CLI call that outlives the shell timeout (about two
minutes) is cut off or moved to the background, and a core, WPML or builder update easily takes
longer. Send the whole `ssh ... '<update>'` command with the harness's background run
(`run_in_background`), which notifies when it exits, and read its output file; never chain
`sleep` and never use `nohup` (see *Shell Hygiene* in `skills/wp-cli-patterns/SKILL.md`). Do not
start a second copy while one runs. Right after a multilingual-suite update `$WP plugin list`
itself can take minutes while the plugin migrates; wait for it instead of retrying.

**Core when the site locale has no package yet.** Core translations for a new release can lag
the release by days. `<v>` is the version `$WP core check-update` offers; pass it as
`$WP core update --version=<v>` when the check below passes. On a site whose locale has no
package for `<v>`, that command stops with `Download failed` (the download URL ends in `-<locale>.zip`) before anything is
changed. Before the core step, ask the update API whether an offer for `<v>` exists in the site
locale (`$WP language core list --status=active --field=language` gives it; `en_US` needs no check):

```bash
curl -sf --max-time 30 "https://api.wordpress.org/core/version-check/1.7/?locale=<locale>" | python3 -c "import sys,json;print([o['version'] for o in json.load(sys.stdin)['offers'] if o.get('locale')=='<locale>'])"
```

If the call fails or returns something that is not JSON, report **API unreachable**, not
"no package", and ask the user before skipping core. When `<v>` is not in that list (or the
list is empty), the locale package is not published yet:
the API then offers only the `en_US` build. Do **not** switch the site to `en_US` to get past
it, because that changes the admin language. Report core as
**skipped: no <locale> package for <v> yet**, update plugins and themes, and tell the user to
retry later or update core from wp-admin once the package appears.
Confirm afterwards that the version did not change and that no `.maintenance` was left behind.

Use `--all --exclude=<csv>` when the answer was "all except". Read the status column per plugin
(`Updated` / `Error`). One failing plugin does not stop the rest; record it.

**Second pass after core moves.** After the first plugin and theme pass, whenever the core
version changes during the run (the core step above, or a core update made later in the same session, for instance once the locale
package appears or the user asks for it), list the plugin and theme updates again with the
Step 1 commands and update what is new: the plugins from the *waiting for core* list of
Step 1, item 3b, show up only now. An "all" answer covers them; after a list answer, ask about
the new ones. Back up their directories into `$B` first, the same way as the first pass. When
core stays put (skipped, failed), the *waiting for core* plugins stay as they are and go to
the report.

**Premium plugins that answer `Download failed. "Unauthorized"`** (or a licence/401 error, or
download a package that is not a zip: `PCLZIP_ERR_BAD_FORMAT`, "Unable to find End of Central Dir
Record signature", where the vendor serves an HTML error page for a non-production domain) have
a licence bound to the production domain. Report each as **skipped**, with the reason and the
options: update it in production, or upload the vendor zip manually. Never try to work around
licensing (no cracked zips, no licence-server spoofing, no editing the licence option).

**Updates only wp-admin can see.** Some paid plugins publish their update through the vendor's
licence check in the dashboard, so WP-CLI answers `Warning: Update package not available`
(`Paquete de actualización no disponible`) or `Plugin already updated` while wp-admin shows a
newer version. That is not a failure of the run and not a reason to retry: record the plugin as
**admin-only**, with the version wp-admin offers, and hand it to the user in the report. Record
**version skew** when a plugin and its companion moved apart — for example Elementor updated but
Elementor Pro not, or WooCommerce updated but one of its paid extensions not — and carry it to
Step 5 and the report as a regression-run flag.

**Plugins bundled with a theme.** Some commercial themes ship their own plugins as zips inside
the theme (look for `<theme>/libs/plugins/*.zip` or a TGMPA list) and expect them at the theme's
version. After a parent-theme update, compare each bundled zip's `Version:` header with the
installed plugin. Install the zip (`$WP plugin install <zip> --force`) only when its version is
**higher** than the installed one (compare with `sort -V`, never string equality), and flag the
pair as one version-skew set. When the installed plugin is already newer or equal, do not
install: `--force` would downgrade it and can break its database migrations. Report the pair
instead. A theme newer than its companion plugin is the usual
cause of a broken front end after a theme update. Install the zips in the same run, right after
the theme, and verify in Step 5 that theme and companion versions match.

## Step 4: Post-update Migrations

Run only those whose plugin is active (`$WP plugin is-active <slug>`), and record each result:

| Plugin | Command |
|---|---|
| WooCommerce | `$WP wc update` (database updates; skip when it reports none pending) |
| Elementor | `$WP elementor update db`, then `$WP elementor flush-css` |
| Elementor Pro | `$WP elementor update db --pro` — skip if Pro was skipped in Step 3 |

After the migrations, refresh the translation packs, since a new core or plugin version can
ship new strings: `$WP language core update`, `$WP language plugin update --all`,
`$WP language theme update --all`. A pack that is not published yet is reported, not an error.

**`update --all` never installs a missing pack.** It only refreshes packs already in
`wp-content/languages/`. A plugin whose site-locale pack was never installed (or was published
after the plugin was) stays untranslated: WP-CLI says `Translations are up to date`, and
wp-admin → Updates still lists the pack under Translations. `$WP language plugin list <slug>`
does not prove it is installed: it can show the site locale as `active` with no file on disk.
Finish with the upgrader that wp-admin's "Update translations" button runs, then confirm
nothing is left:

```bash
$WP eval 'require_once ABSPATH . "wp-admin/includes/file.php"; require_once ABSPATH . "wp-admin/includes/class-wp-upgrader.php"; $refresh = function () { wp_clean_update_cache(); wp_version_check(); wp_update_plugins(); wp_update_themes(); }; $refresh(); $u = wp_get_translation_updates(); foreach ($u as $t) { echo "install: {$t->type} {$t->slug} {$t->language} {$t->version}\n"; } if ($u) { (new Language_Pack_Upgrader(new Automatic_Upgrader_Skin()))->bulk_upgrade($u); } $refresh(); foreach (["update_core", "update_plugins", "update_themes"] as $k) { $s = get_site_transient($k); if (!isset($s->translations)) { echo "pending=unknown ($k: no answer from the update API)\n"; exit(1); } } $left = wp_get_translation_updates(); foreach ($left as $t) { echo "left: {$t->type} {$t->slug} {$t->language}\n"; } echo "pending=", count($left), "\n";'
```

Report each `install:` line, and `pending=0` as the result. A `left:` line is reported with its
slug, not hidden or retried blindly. `pending=unknown` means the update API did not answer: report
the translations as not checked, never as done. `$WP language plugin install` takes no `--force`
flag, so do not reach for it here.

Then `$WP rewrite flush` if permalinks are in use and a plugin that registers post types or
endpoints changed, and `$WP cache flush`. A command that does not exist for the installed
version is reported, not retried with guessed flags.

## Step 5: Verify

1. **Key pages**: home, shop or blog index, one product or post, cart, checkout, `wp-login.php`
   (those that exist). For each, HTTP status and total time:
   `curl -s -o /dev/null -w '%{http_code} %{time_total}\n' -L --max-time 30 <url>`. Expect 200
   (login 200, cart/checkout 200). Paced requests only; on a public host do not burst.
2. **debug.log**: read only the bytes after the Step 1 mark; list new `Fatal error`,
   `Uncaught` and `Parse error` lines. A new fatal is a failure, not a note.
3. **Head scripts**: when the site had performance work (deferred or delayed scripts, or a
   page-cache/optimizer plugin), compare the render-blocking `<script src>` in the home page
   `<head>` with and without `defer`/`async`/`type=module` against the pre-update count taken
   in Step 1, item 2 (same command); a new blocking script is a regression to report.
4. **Regression suite**: if `.wp-audit/suite/` exists (the shopper-flow suite installed by
   `/wp-audit`), run `REGRESSION_LABEL=after npm run test:regression` there and
   `npm run regression:compare -- before after`, and quote the pass/fail counts. It is meant for
   a local clone and never places an order; it is not an audit pass, so do not point
   `bin/audit-suite.sh` at the site for this. On production do not run it unless
   the user asks, and then through `bin/prod-gate.sh` as `browser-suite.md` describes. A flow
   that went PASS to SKIP is a regression, not a note. If there is no baseline or no suite, say
   "regression suite not available" and list the manual flows to click (add to cart, checkout,
   login, search); do not invent a substitute. The first admin-side load after an update can
   time out while caches rebuild: retry that one section once before reporting it FAIL.
5. **Critical CSS cuts**: when the active theme has an `assets/build.json` manifest, run
   `node ${CLAUDE_PLUGIN_ROOT}/bin/assets-fresh.mjs <theme-dir>` (add `--root <wp-root>` when
   the manifest pins core or plugin sheets by path). A core, plugin or builder update rewrites
   the sheets the cuts were taken from, and the cuts go stale in silence. Exit `1`
   ("regenerate critical cuts") is reported as a finding with the project's cut-regeneration
   step; do not regenerate them here. Exit `2` (bad usage or an unreadable manifest) is a tool
   error (it also covers a manifest that lists no sheet and no cut): report it as "critical cuts not checked" with its message, never as stale cuts. No manifest prints SKIP and is not a finding.
6. Extra attention to anything flagged as version skew in Step 3.

## Step 6: Clone-aware Checks

On a local clone, after Step 5, re-check that updates did not undo the
isolation. Read the state, change nothing without asking:

- Outgoing mail is still disabled (`wp-content/mu-plugins/00-clone-isolation.php` is still
  present; it captures mail at `pre_wp_mail`, so do not look for an overridden `wp_mail`).
- Payment gateways that are enabled now were already enabled in Step 1's list (`$WP eval`
  listing enabled WooCommerce gateways, compared with that list); a newly enabled one is a
  regression.
- `DISABLE_WP_CRON` and the disabled-plugin set are unchanged; no plugin that was inactive is
  now active.

Anything re-enabled is reported as a regression with the command that turns it off again;
offer it, do not run it silently. The live-gateway-key gate is in Step 1, item 2, before the update.

## Step 7: Report

Print one block, then the rollback:

- Versions before and after for core, each plugin and theme.
- Skipped items with reason (licence, **admin-only**, held parent theme, excluded, no core
  package for the locale, **waiting for core** with the version it needs) and the next option.
- For each plugin updated in the second pass, its `requires_php`: the target environments of
  Step 8 must run at least that PHP, and a clone's PHP says nothing about theirs.
- Migrations run and their outcome; version skew flagged.
- Verification: page table, new fatals (count), head-script result, suite result.
- Next: when the update will be pushed to staging or production, Step 8 snapshots each
  environment before the push and compares it after.
- Backup path and its contents.
- Commits made since the last reviewed point (git roots only).
- **Rollback**: `bash "${CLAUDE_PLUGIN_ROOT}/bin/wp-restore.sh" '<wp-root>' "$B" --wrapper "$WP"`
  (checks the sums, imports `db.sql`, verifies the site URL and counts; `--wrapper` because the
  project may have no manifest; when the update left the site unable to answer `option get siteurl`,
  add `--yes --no-pre-restore`: a broken database cannot be copied first); then restore files by extracting the matching tar
  over the root (`tar -xzf "$B/plugins.tar.gz" -C <wp-root>/wp-content` after removing the
  updated plugin directories; `tar -xzf "$B/core.tar.gz" -C <wp-root>` for core), then
  `$WP cache flush`. Database migrations in Step 4 are only undone by the db import, so restore
  both together.

## Step 8: After the Push (staging, production)

A site shipped with `/wp-deploy` already has this measurement: skip this step there.

`/wp-update` verified the root it ran on. When the update then reaches staging or production by
`git push` (or any other deploy), measure the live site around that push. Run this step once per
environment, in rollout order, and only after Step 5 passed on the clone.

1. **URLs.** The key pages of Step 5, item 1, mapped onto the environment's URL: read
   `environments.<name>.url` for the entry whose role is `staging` or `prod` (`wp-config.mjs`
   wrote them). No such entry: ask for the URL; never guess a host.
2. **Before the push**, snapshot that environment. Snapshots go in this run's backup folder
   `$B`, never under the WordPress root:

   ```bash
   node "${CLAUDE_PLUGIN_ROOT}/bin/canary.mjs" snapshot <url>... --out "$B/canary-<env>-before.json"
   ```

   On production, wrap the same command in the pacing gate:
   `bash "${CLAUDE_PLUGIN_ROOT}/bin/prod-gate.sh" --prod <host> -- node "${CLAUDE_PLUGIN_ROOT}/bin/canary.mjs" snapshot …`.
   Exit `2` means nothing was measured (no browser, or no page loaded): say "canary not run"
   with its message and ask before pushing without a baseline.
3. **After the push** (and after the host's cache purge, if it has one), take
   `canary-<env>-after.json` the same way, then compare:

   ```bash
   node "${CLAUDE_PLUGIN_ROOT}/bin/canary.mjs" compare "$B/canary-<env>-before.json" "$B/canary-<env>-after.json"
   ```

   Quote the table. Exit `1` lists regressions: a page whose status broke, a new console error,
   a same-site asset that now fails, a landmark (`h1`, header, nav, main, footer) that
   disappeared, a page that now lands on another URL (login, maintenance), or a page that no
   longer loads. A regression stops the promotion to the next
   environment: report it with the table and the Step 7 rollback, and push nothing further
   until the user decides. A `warn` (slower page, changed title, a page already failing before
   the push) is reported, not blocking.
