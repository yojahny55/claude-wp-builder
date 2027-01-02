# /wp-clone — Path A

`commands/wp-clone.md` sends the run here at Path A. Follow it in order; nothing in it is optional background.

## Contents

- A1 — Check Prerequisites
- A2 — Verify SSH Connectivity
- A3 — Check Remote WP-CLI
- A3.5 — Inventory Remote Dependencies
- Split the list by what the operator can do about it
- Write it down, and say where
- A4 — Export Remote Database (measure first, compress, resumable)
- A5 — Download Database Dump
- A6 — Detect Remote Upload Size
- A7 — Rsync Uploads
- A8 — Extract Remote Domain
- A9 — Run /wp-create Locally
- A10 — Import Database
- A11 — Search-Replace URLs
- A12 — Fix Up
- A13 — Fix Permissions

### A1: Check Prerequisites

Verify that `ssh`, `scp`, and `rsync` are available locally:

```bash
bash -c "command -v ssh && command -v scp && command -v rsync"
```

If any tool is missing, abort with a clear message:
> "Missing required tool: `<tool>`. Install it before running SSH clone."

### A2: Verify SSH Connectivity

Test that the SSH connection works and that the remote path exists:

```bash
bash -c "ssh -o ConnectTimeout=10 -o BatchMode=yes user@host 'test -d /remote/path && echo OK'"
```

If this fails, inform the user:
> "Cannot connect via SSH. Check that:
> 1. SSH key is configured for user@host
> 2. The remote path exists
> 3. The user has read access to the WordPress directory"

### A3: Check Remote WP-CLI

Check if WP-CLI is available on the remote server:

```bash
bash -c "ssh user@host 'which wp || command -v wp'"
```

If WP-CLI is not available on the remote, warn the user and ask them to either install it remotely or switch to Path B (manual export via phpMyAdmin).

### A3.5: Inventory Remote Dependencies

**This clone transfers the database and `wp-content/uploads/`. It does not transfer plugins
or themes.** The imported database will name the source site's active plugins and its active
theme, and none of those files will be present unless `/wp-create`'s profile happened to
install the same ones. WordPress deactivates a plugin whose file is missing and falls back
off a missing theme, so the first page load is a site with most of its behaviour gone.

**Take the inventory now, while the SSH session is open.** After the clone the source is
unreachable, and the local database can only report plugin *names* — not their versions, and
not whether they can be obtained at all. This is the one moment the authoritative answer is
available:

```bash
bash -c "ssh user@host 'cd /remote/path && wp plugin list --fields=name,title,status,version --format=csv'"
bash -c "ssh user@host 'cd /remote/path && wp theme list --fields=name,status,version --format=csv'"
```

### Split the list by what the operator can do about it

**Bundled plugins first.** A plugin claude-wp-builder ships — `store-kit` — is not on
WordPress.org and is not the client's to supply: it comes back from this repository. Check the
plugin root before asking WordPress.org, and read the bundled file's header:

```bash
bash -c "sed -n 's/^ \* Plugin Name: *//p' '${CLAUDE_PLUGIN_ROOT}/plugins/<slug>/<slug>.php' 2>/dev/null"
```

The plugin is `bundled` only when `plugins/<slug>/<slug>.php` exists **and** its `Plugin Name:`
header prints exactly the `title` the source reported for that slug in the inventory above. A
missing file prints nothing; a different name is a same-slug plugin that is not ours, and goes
through the WordPress.org split below like any other.

A `bundled` answer is reported as "shipped by claude-wp-builder — reinstall with `/wp-woo-setup`",
which copies and activates it. Only the rest go through the WordPress.org split below.

For each plugin and theme the source has **active** and the destination does not have on
disk, decide which of three groups it belongs to:

```bash
bash -c "curl -s -o /dev/null -w '%{http_code}' 'https://api.wordpress.org/plugins/info/1.2/?action=plugin_information&request\[slug\]=<slug>'"
```

| Answer | Group | Report |
|---|---|---|
| `200` | on WP.org — **recoverable** | the exact command, pinned to the source's version |
| `404` | not on WP.org — custom, licensed or premium | the clone is **incomplete** until someone supplies the files |
| anything else, or no network | **unknown** | say it could not be classified |

**Never guess the third row into one of the first two.** A network failure that silently
reports a licensed plugin as "available on WP.org" sends the operator to run a command that
installs a *different* plugin which happens to share a slug, and a failure that reports an
ordinary plugin as licensed sends them to ask a client for a file they could have downloaded.
Unknown is a real answer and the only honest one when the check did not complete.

Already present locally — `/wp-create`'s profile installed some of these — is silent. A list
that repeats what is already there buries the part that needs action.

### Write it down, and say where

```
=== Dependency inventory ===
Recoverable — install these (versions from the source):
  wp plugin install contact-form-7 --version=6.0.1 --activate
  wp plugin install wordpress-seo --version=23.4 --activate

Bundled with claude-wp-builder — reinstall with /wp-woo-setup:
  store-kit                  1.0.0

Not on WordPress.org — this clone is incomplete without them:
  woocommerce-subscriptions  6.4.1   (active on the source)
  acf-pro                    6.3.6   (active on the source)
  → These need the client's own copies. Nothing local can obtain them.

Could not classify (no network):
  some-plugin-slug           1.2.0

Already installed locally — nothing to do:
  akismet, woocommerce
```

Write the same content to `~/.wp-clone-backups/<project-slug>-<timestamp>-dependencies.md`,
beside the destination backup from Step 1.5, and print the path.

An inventory that exists only in the terminal is one the operator cannot act on tomorrow —
and this is the list they work through *after* the clone, once the site is up and obviously
missing things. It goes next to the backup rather than into the project because it is an
artifact of this clone, not part of the site, and nothing generated here should end up
committed to the project's repository.

### A4: Export Remote Database

**Measure before dumping.** An unmeasured dump of a store or a busy site can be gigabytes of
logs, queues and sessions. Ask the remote database what weighs what:

```bash
bash -c "ssh user@host \"cd /remote/path && wp db query 'SELECT table_name, ROUND((data_length+index_length)/1048576,1) AS mb FROM information_schema.tables WHERE table_schema=DATABASE() ORDER BY (data_length+index_length) DESC LIMIT 10' --skip-column-names\""
```

Show the top 10 with their total. Then offer to exclude tables that are logs, queues, sessions
or cache (for example `*_actionscheduler_*`, `*_woocommerce_sessions`, `*_wsal_*`, `*_404_logs`,
`*_email_logs`, `*_wc_admin_note*`, `*_redirection_logs`, `*_statistics_*`). Never offer a table
that holds posts, options, users or plugin settings. Pass the chosen ones as
`--exclude_tables=<list>` (a comma-separated list; resolve wildcards with `wp db tables
'<pattern>' --format=csv`). Say in the summary which tables were left out.

**If the source runs `wp envsync`** (`wp help envsync` succeeds remotely, or the manifest of the
source records `sync.tool: envsync`), offer it as the alternative transport for the database
and uploads (see the `wp-environments` skill, `references/sync-environments.md`) instead of
the SSH dump below.

**The dump is the whole production database** — customer records, order rows, password
hashes, and whatever API keys and tokens the site keeps in `wp_options`. It exists, briefly,
as a plain file on two machines. Both copies get a unique name and owner-only permissions,
and both are deleted.

Pick the remote path first, and keep it for A5:

```bash
bash -c "REMOTE_DUMP=\$(ssh user@host 'mktemp -t wp-clone-XXXXXXXX.sql.gz') && echo \$REMOTE_DUMP"
```

`mktemp`, never a fixed name under `/tmp`, for two independent reasons. A predictable
path in a world-writable directory on a **production** server is a name an unprivileged local
user can wait for. And two clones running at once against the same machine would otherwise
share one filename — the second export overwrites the first, and the first clone imports the
second site's database into its own destination, with nothing to say so.

Export with a restrictive umask so the file is never briefly world-readable:

```bash
bash -c "ssh user@host \"cd /remote/path && umask 077 && wp db export - --single-transaction --allow-root | gzip > '\$REMOTE_DUMP'\""
```

`--single-transaction` takes a consistent snapshot of InnoDB tables without locking the live
site, and `gzip` compresses in transit so the dump is written once and is a fraction of the
size. The pipe reports `gzip`'s result, not the export's: an export that dies halfway leaves a
short dump inside a perfectly valid `.gz`, so exit `0` and `gzip -t` both pass on it. The
footer that `mysqldump` and `mariadb-dump` write last is what proves the dump is whole:

```bash
bash -c "ssh user@host \"gzip -t '\$REMOTE_DUMP' && gunzip -c '\$REMOTE_DUMP' | tail -n 5 | grep -c 'Dump completed'\""
```

**No `Dump completed`, no import.** When this prints `0` or fails, delete the remote file (A5
has the command), show what the export wrote to stderr and stop. Do not download it: a cut dump
imports without one error and leaves a site that lacks the tables it never reached. If the
server's client configuration turns dump comments off there is no footer either; say so, and
let the operator export it and come back through Path B.

`umask 077` applies to files the command creates, so it has to be set in the same shell as
the export — `chmod` afterwards leaves a window in which the dump already exists with the
default mode.

### A5: Download Database Dump

```bash
bash -c "LOCAL_DUMP=\$(mktemp -t wp-clone-XXXXXXXX.sql) && chmod 600 \"\$LOCAL_DUMP\" && cp -p \"\$LOCAL_DUMP\" \"\$LOCAL_DUMP.gz\" && rsync --partial --progress user@host:\"\$REMOTE_DUMP\" \"\$LOCAL_DUMP.gz\" && gunzip -f \"\$LOCAL_DUMP.gz\" && echo \$LOCAL_DUMP"
```

`rsync --partial` keeps what arrived, so a dropped connection resumes with the same command
instead of restarting; re-run only the `rsync` with the same `$LOCAL_DUMP.gz` and `$REMOTE_DUMP`, then `gunzip -f`.

Check the same footer on what arrived, and stop if it is missing:

```bash
bash -c "tail -n 5 \"\$LOCAL_DUMP\" | grep -c 'Dump completed'"
```

**Delete the remote copy whether or not the transfer worked:**

```bash
bash -c "ssh user@host \"rm -f '\$REMOTE_DUMP'\""
```

Run this even when the `scp` above failed, and say so if it cannot be reached. A failed
clone is exactly the run that leaves a production database sitting on a production server:
the transfer is the step most likely to break, and a cleanup that only runs on success is
absent from every case that needed it.

`$LOCAL_DUMP` carries to A10, which imports it, and to A10's cleanup, which deletes it.
**The local copy is not self-cleaning.** `/tmp` survives until a reboot or a distribution's
tmpfiles timer, which is days — long enough that the dump outlives every memory of the
clone that made it.

### A6: Detect Remote Upload Size

Before syncing uploads, check the size to warn about large transfers:

```bash
bash -c "ssh user@host 'du -sh /remote/path/wp-content/uploads/ 2>/dev/null'"
```

**If uploads are larger than 1 GB**, warn the user:
> "The remote uploads directory is `<size>`. This may take a while to sync. Options:
> 1. Continue with full sync
> 2. Skip uploads for now (you can rsync later)
> 3. Use `--exclude='*.mp4' --exclude='*.zip'` to skip large files"

Ask the user which option they prefer before proceeding.

### A7: Rsync Uploads

**Run Step 1.5 (The Destination Gate) first if it has not run yet in this clone.** `rsync`
overwrites matching paths under `wp-content/uploads/`, and an occupied destination has files
there that this clone did not put there.

```bash
bash -c "rsync -avz --progress user@host:/remote/path/wp-content/uploads/ /local/path/wp-content/uploads/"
```

### A8: Extract Remote Domain

Get the remote site URL for search-replace later:

```bash
bash -c "ssh user@host 'cd /remote/path && wp option get siteurl 2>/dev/null'"
```

Store the remote domain (e.g., `staging.example.com`) for the search-replace step.

### A9: Run /wp-create Locally

Run the `/wp-create` command to set up the local WordPress environment at the `--to=` path. This handles WordPress download, database creation, web server configuration, and all environment setup.

If WordPress files already exist at the destination (e.g., from a previous clone attempt), use adopt mode.

**When the destination is already a working local site** — its vhost, database and WP-CLI
already serve it, but it has no `.wp-create.json` — ask with `AskUserQuestion` before running
`/wp-create`:

```
The destination already runs WordPress and was not created by /wp-create.
  [A] Register it with /wp-adopt and import into it — nothing about its environment changes (recommended)
  [B] Run /wp-create in Adopt Mode — reconfigures vhost, SSL, hosts entry and options for it
```

On A, run `${CLAUDE_PLUGIN_ROOT}/commands/wp-adopt.md` Steps 2 to 5 against the
destination instead of `/wp-create`, then continue with A10. The Destination Gate (Step 1.5)
still runs at A10 and still backs up the database it is about to replace. Adoption registers
the destination; it does not make it disposable.

### A10: Import Database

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

**Exit `3` policy:** `destination-adopt`, defined in `${CLAUDE_PLUGIN_ROOT}/skills/wp-manifest-gate/SKILL.md`. Read it when the validator exits `3`.

This runs after A9, not before Step 0 — the manifest does not exist until `/wp-create`
has finished creating it.

**Now run Step 1.5 (The Destination Gate).** If A7 already ran it in this clone, add `--db-only`
to its measurement: the files in `uploads/` are now the ones A7 copied. This is the last moment before the import
replaces the destination database, and the first at which the destination is known — which
is why the gate executes here rather than where it is written. Do not run `wp db import`
until it has passed.

Read `.wp-create.json` from the local project to get the `$WP` wrapper:

**Now run Step 5.4 (Isolate the Clone — before the import).** The mail guard and
the cron constant are files; they must be in place before anything boots WordPress
against the source site's database, and the import does not remove them.

```bash
bash -c "$WP db import \"\$LOCAL_DUMP\""
```

**Then delete the local dump, and delete it whether the import succeeded or not:**

```bash
bash -c "rm -f \"\$LOCAL_DUMP\""
```

A failed import is the case that matters. It is the run the operator retries, investigates,
or abandons — and the one where a full production database is most likely to be left in
`/tmp` and forgotten, because nobody tidies up after a command that did not finish. The
dump has served its only purpose the moment the import returns, either way.

Report the deletion in the final summary. A dump that was written and then removed is
something the operator should be able to confirm rather than assume.

### A11: Search-Replace URLs

Replace the remote domain with the local domain from `.wp-create.json`:

```bash
bash -c "$WP search-replace 'staging.example.com' 'local-clone.local.com' --all-tables --precise"
```

Also handle protocol changes if needed (https to http or vice versa):

```bash
bash -c "$WP search-replace 'https://staging.example.com' 'https://local-clone.local.com' --all-tables --precise"
```

**Second pass: the JSON-escaped form.** Elementor stores URLs JSON-escaped in the postmeta
rows `_elementor_data` and `_elementor_element_cache`, where every slash is `\/`
(`https:\/\/staging.example.com`). The plain pass above never matches that text, so a clone keeps
banners and assets pointing at production. Run the same replacement on the escaped strings,
for each scheme the first pass covered, with and without `www.`:

```bash
bash -c "$WP search-replace 'https:\/\/staging.example.com' 'https:\/\/local-clone.local.com' --all-tables --precise"
bash -c "$WP search-replace 'http:\/\/staging.example.com' 'http:\/\/local-clone.local.com' --all-tables --precise"
```

Quoting: inside the outer double quotes a backslash before `/` is kept as written, and the
inner single quotes pass it to WP-CLI untouched, so the command above is exact. Do not
double the backslashes. Repeat both lines for the `www.` host when the source site used it.
`--precise` unserializes PHP-serialized values; the escaped text sits inside JSON strings, so
a serialized string whose length changes is still rewritten safely, but a bare byte replace
of serialized data would corrupt its length prefixes. When Elementor is active, regenerate
its CSS, which also holds absolute URLs:

```bash
bash -c "$WP elementor flush-css"
```

### A12: Fix Up

```bash
bash -c "$WP cache flush"
bash -c "$WP rewrite flush"
```

### A13: Fix Permissions

```bash
bash -c "bash ${CLAUDE_PLUGIN_ROOT}/bin/wp-env-setup.sh permissions --path=/local/path"
```

Skip to **Step 5.5: Isolate the Clone — after the import**.
