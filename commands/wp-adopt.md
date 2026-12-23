---
description: Register an existing WordPress site this plugin did not build — read-only detection of WP-CLI, theme, code scope and plugin stack, so /wp-audit, /wp-debug and /wp-clone can run against it
allowed-tools: Read, Bash, AskUserQuestion
argument-hint: "[<wordpress-root>] [--wrapper=\"<wp-cli command>\"]"
---

# WP Adopt — Register an Existing Site

Registers a WordPress site that was not created by `/wp-create`: a client site built on a
commercial theme, an inherited install, a local copy of a production site. It writes the
two files every other command reads first — `.wp-create.json` with `"origin": "adopted"`,
and the generated block in `.claude/CLAUDE.md` — and nothing else.

**This command never changes the site.** It runs one read-only WP-CLI probe and reads theme
files. No vhost, no SSL, no options, no plugin installs, no database writes. That is the
difference from `/wp-create`'s Adopt Mode, which *reconfigures* an existing install into a
`/wp-create` environment. Use `/wp-create` when you want this plugin to own the environment;
use `/wp-adopt` when the site is already served and you only want to audit, debug or clone it.

`/wp-audit`, `/wp-debug` and `/wp-clone` run these steps themselves when their manifest gate
exits `3`, after asking. Run `/wp-adopt` directly to register a site ahead of time.

## Step 1: Resolve the root and check it is not registered

`${PROJECT_PATH}` here is the WordPress root — the directory holding `wp-load.php` — taken
from `$ARGUMENTS`, or the working directory when none is given.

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

**Exit `3` policy:** `register`, defined in `${CLAUDE_PLUGIN_ROOT}/skills/wp-manifest-gate/SKILL.md`. Read it when the validator exits `3`.

## Step 2: Probe (dry run)

```bash
bash -c 'node "${1}/bin/wp-config.mjs" adopt "${2}" --dry-run' _ "${CLAUDE_PLUGIN_ROOT}" '${PROJECT_PATH}'
```

Re-registering a site whose manifest is wrong (a blank scaffold the real site was restored
over, found by `wp-config.mjs drift`): add `--replace`. The old manifest is kept as
`.wp-create.json.bak-<timestamp>` in `~/.local/state/wp-builder-backups/<root>-<hash>/`
(`$XDG_STATE_HOME` is honoured, the newest 20 are kept), never in the site root, where the web
server would serve it and git would commit it; without the flag `adopt` refuses.

When the manifest being replaced is a real adoption or build (not a blank scaffold), `--replace`
carries its decisions over instead of re-proposing them: the `audit` block, the `store` block,
`project.adopted`, and as defaults the prefix, the industry and the editable and read-only code
scope (paths that no longer exist are dropped; plugins or themes in neither old list get the
normal proposal). An explicit flag still wins. The dry-run JSON lists what was kept in
`carried_over`; present it with the proposal. Over a blank scaffold nothing is carried. If only
the plugin list changed, `wp-config.mjs refresh` is the lighter tool and needs no re-adoption.

The probe prints its JSON between `<<WPCB-PROBE>>` markers and only that region is parsed, so a
plugin's PHP notices or a logger flushing at shutdown no longer fail it. For a site that is
noisy in other ways, `bin/wp-quiet.sh <wrapper>` filters stdout. A `--wrapper` that points into
a temp directory is used for the probe and **not** stored in the manifest, which keeps the
detected wrapper (`--persist-wrapper` overrides this); a wrapper that is how the site is
really reached (`ddev wp`, `docker exec … wp`) is stored as before.

Pass `--wrapper="<command>"` when `$ARGUMENTS` gave one. Without it the wrapper is detected:
`.ddev/config.yaml` → `ddev wp`, `.lando.yml` → `lando wp`, otherwise `wp --path=<root>`.
A site in a plain Docker container needs the wrapper passed explicitly
(`--wrapper="docker exec <container> wp --allow-root"`).

On a non-zero exit, report the message verbatim. A failed probe usually means the wrong
wrapper, or a plugin that prints output while WordPress boots. Ask for the wrapper with
`AskUserQuestion` and retry once. Multisite is refused, and that refusal is final.

The dry run prints JSON: `manifest` (the proposal), `reasons` (why each path went where it
went), `prefix_source`, `conflicts` (two plugins active for one concern), `problems`
(what `validate` would refuse), `carried_over`, `code_home_needed` and `code_home_options`.
Add `--json` to any `adopt` call (dry run or real) to guarantee that stdout is that one JSON
document and nothing else: the `ok:`/`note:` lines of a real run come back in its `notes`
array and the backup path in `backup`. Parse that, never the human lines.

## Step 3: Confirm the proposal with the operator

Present it compactly, then confirm the values that were guessed. The probe measures
everything else.

```
=== Adoption proposal: <project.name> ===
  URL           <wordpress.url>
  WP-CLI        <wp_cli.wrapper>
  Theme         <theme.slug> (parent: <theme.parent or none>)
  Languages     <primary> + <additional> (i18n strategy: <polylang|none>)
  Stack         seo=<…> security=<…> fields=<…> multilingual=<…> builder=<…> cache=<…>
  Prefix        <project.prefix>   (<prefix_source>)

  Editable code (the audit may propose fixes here)
    <path>   <reason>
  Read-only code (audited, reported, never edited)
    <path>   <reason>
```

Ask with `AskUserQuestion`, one question each:

1. **Code scope.** The split comes from the update transients. Code that no updater knows
   is proposed as editable. That signal is wrong in two known ways:
   - A vendor add-on bundled with a commercial theme has no updater of its own, so it looks
     like the site's own code.
   - A site that has never checked for updates has empty transients, so every plugin looks
     like the site's own code.

   **Re-verify the first case before offering the list.** For each plugin the transient
   signal proposed as editable, read its `Author` and `Plugin URI` headers — `$WP plugin
   get` has no field for `Plugin URI`, so read what WordPress parses:
   ```bash
   $WP eval 'require_once ABSPATH . "wp-admin/includes/plugin.php";
     foreach ( get_plugins() as $file => $h ) { echo $file, "\t", $h["Author"], "\t", $h["PluginURI"], "\n"; }'
   ```
   Then look its slug up on the wp.org plugin directory (`-g`: the `[slug]` brackets are
   literal; without it curl reads them as a glob and exits 3):
   ```bash
   curl -gsS --max-time 15 -w '\nHTTP %{http_code}\n' \
     "https://api.wordpress.org/plugins/info/1.2/?action=plugin_information&request[slug]=<slug>"
   ```
   This lookup goes to wp.org only — which already receives every installed plugin's header
   on WordPress's own update checks — and never to a third-party vulnerability feed. Read
   the body before the status, since wp.org answers "not found" with an `error` body:
   - **Matching listing** — a listing whose author or home agrees with the header. *Author*:
     strip HTML tags from the API's `author`, decode entities, trim and case-fold, and
     compare with the header's `Author` treated the same way. *Home*: the host of the API's
     `homepage` equals the host of the header's `Plugin URI`, both lowercased and without a
     leading `www.`. Either one is enough; an empty value on either side never agrees. A public plugin, not site code: propose it as
     vendor code, since its next update overwrites any edit.
   - **No listing** — `error` is `Plugin not found.`, **or a listing where neither author nor
     home agrees** — a premium plugin can share its slug with an unrelated wp.org plugin, so
     a slug match alone proves nothing. When the header names an author, propose it as
     vendor code (a paid multi-currency plugin or a paid slider bundled with a commercial
     theme). An agency that built the site's own plugin also fills in `Author`, so this is
     a proposal, never a decision.
   - **Closed** — `error` is `closed`, with `closed_date` and `reason`. It was a wp.org
     plugin and gets no more updates from there, so nothing will overwrite an edit: do not
     propose it as vendor code. Keep it in the editable list, marked `closed on wp.org
     <closed_date> (<reason>)`; `/wp-audit` reports the closure under SEC-042.
   - **Lookup failed** — any other `error`, a body that is not a JSON object, any other
     non-2xx status, a timeout or no route to `api.wordpress.org`: keep the transient signal — the plugin stays in the
     editable list — and mark it `not verified (wp.org unreachable)` in the proposal. An
     author header alone is not enough to move anything.

   **Never move a plugin in silence.** Present two multi-selects, both pre-selected, so the
   operator sees and can reverse every proposal:
   - *Editable code* — what is still proposed as the site's own. Anything deselected moves to
     read-only.
   - *Looks vendor-supplied — proposed read-only* — each re-verified plugin with its reason
     (`public wp.org plugin` or `Author: <name>, no matching wp.org listing`). Anything
     deselected goes back to editable.
   `/wp-audit` prints a reminder later if a vendor-looking plugin is still sitting in
   `code_scope.editable`, but that is a safety net for a site adopted before this check
   existed — it is not a substitute for getting the split right here.

   **The parent of a child theme is always read-only.** An update overwrites it, so do not
   offer to move it.
2. **Function prefix.** Offer the inferred one first, marked recommended. The operator can
   type another. `<parent>_child_` beats `<parent>_`, because the parent's prefix belongs
   to the vendor.
3. **Industry.** This value picks between Organization and LocalBusiness schema in
   `/wp-audit`. Offer `unknown` when the operator has no answer.

4. **Where site-owned code lives.** Ask only when the dry run says `code_home_needed: true`:
   nothing in the editable scope is code the site owns (a commercial theme with no child
   theme, and at most a sync or deploy plugin as the only editable plugin). Hook-based audit
   fixes then have nowhere to go, and the answer is asked once here, not improvised per fix.
   Offer `code_home_options` with a one-line reason each:
   - **Child theme** (`<parent>-child`): theme-bound code (template overrides, styles,
     theme hooks). Recommended when the theme is the site's front end.
   - **Site plugin**: code that must survive a theme change (CPTs, shortcodes, tracking, security headers).
   - **mu-plugin**: always loaded, cannot be deactivated from the admin; for small, critical hooks.

   Pass the answer as `--code-home=child-theme|site-plugin|mu-plugin` (and
   `--code-home-path=<path>` to change the proposed location). Adoption only **records** it in
   `code_home` (`kind`, `path`, `created`, and `parent` for a child theme); it creates nothing,
   because this command never writes to the site. A path that already exists joins
   `code_scope.editable`. Change the answer later with `wp-config.mjs code-home '${PROJECT_PATH}' --kind=<kind>`.

   **When the answer is a child theme**, say the cost before it is built: `theme_mods_<parent>`
   (Customizer colors, logo, menu locations, widget areas) is stored per theme, so activating a
   new child starts from empty settings. `wp-config.mjs code-home` prints the copy to run
   **before** the child is activated:
   ```bash
   $WP option get theme_mods_<parent> --format=json | $WP option update theme_mods_<child> --format=json
   $WP theme activate <child>
   ```
   Additional CSS and widget content are per theme too; compare them after the switch. The
   switch itself changes how the site renders, so it follows the design-consultation rule: show
   the operator before and after, do not do it silently.

Report every `conflicts` line as-is, for example two SEO plugins active at once. It is a
finding about the site, not something to resolve here.

## Step 4: Write

Run the real adoption with the confirmed values as flags. Paths are comma-separated and
relative to the WordPress root. Pass `--read-only=` with an empty value when nothing is
read-only.

```bash
bash -c 'node "${1}/bin/wp-config.mjs" adopt "${2}" "${@:3}"' _ "${CLAUDE_PLUGIN_ROOT}" '${PROJECT_PATH}' \
  --wrapper='<wrapper>' --prefix='<prefix>' --industry='<industry>' \
  --editable='<path>,<path>' --read-only='<path>,<path>' [--code-home=<kind>] --json
```

**Own plugins kept in another repo.** A plugin the operator wrote but maintains in its own repo
(installed into the site by a copy script or a zip) looks like editable code to detection, and
editing the site copy is lost at the next install. Ask once whether any proposed-editable
plugin is such a copy; for each yes run `wp-config.mjs code-scope '${PROJECT_PATH}' external
<path> [--repo=<repo>] [--install=<how it reaches the site>]` after the adoption. Audits then
report its findings as `Fix: manual`, `Owner: <repo>` and never edit it here. A re-adoption
with `--replace` keeps the external list.

It re-probes, validates and writes nothing if validation fails. On success it writes
`.wp-create.json` and renders the generated block into `.claude/CLAUDE.md`. Everything the
operator wrote in that file outside the markers is kept. Then confirm:

```bash
bash -c 'node "${1}/bin/wp-config.mjs" validate "${2}"' _ "${CLAUDE_PLUGIN_ROOT}" '${PROJECT_PATH}'
```

It must exit `0`.

**Remote environments (read-only on the site).** When `ix-wp-envsync` is in the adopted
manifest's `plugins.installed`, list its environments and register each one by name. Both
commands only read the site; the second only writes the manifest:

```bash
bash -c "$WP envsync env list"
bash -c 'node "${1}/bin/wp-config.mjs" env-set "${2}" "${@:3}"' _ "${CLAUDE_PLUGIN_ROOT}" '${PROJECT_PATH}' \
  --name=<name> --role=<local|staging|prod> --url=<url> --sync=envsync --transport=<http|https>
```

`adopt`, `refresh` and `drift` also detect this themselves when `ix-wp-envsync` is active: they
read its `ixes_envs` option inside the site's PHP, keep only each environment's name, url and
stated role (its tokens never leave the site), and print a `note:` with the exact `env-set`
command for every environment the manifest lacks (`adopt --dry-run --json` lists them in
`environments_proposed`; `wp-config.mjs env-detect '${PROJECT_PATH}'` prints just that).
Nothing is written until the operator confirms the role and runs it; an environment named
`prod`, `production` or `live` is proposed as `prod`, any other needs an answer.

Pass `--allow-http` only for an `http` environment the operator confirms on purpose. Ask the
operator for any `role` the listing does not state, and never record a token: it goes in the
gitignored `.wp-create.json` sibling `.wp-create.local.json` by hand (see `wp-environments`,
section 8). Then run `wp-config.mjs refresh '${PROJECT_PATH}'` so `stack` and the plugin list are
current, and `validate` again; it must exit `0`.

**After a plugin is deleted**, never edit `.wp-create.json` by hand: `wp-config.mjs refresh`
drops every plugin no longer on disk from `plugins.installed` and from `code_scope`, and
regenerates the CLAUDE.md block in the same step. `wp-config.mjs remove-plugin '${PROJECT_PATH}' <slug>`
does the same by name when WP-CLI cannot be probed.

## Step 5: Say what was written, and where it may go

```
✓ Adopted <project.name> — nothing on the site was changed.
  Wrote: .wp-create.json (origin: adopted)
         .claude/CLAUDE.md (generated block)
```

If the root is a git repository, check `git check-ignore` for both files and say whether
each one would be committed. Committing them is the operator's decision, and a shared
repository may not want another tool's config in it.

Then run `node ${CLAUDE_PLUGIN_ROOT}/bin/wp-config.mjs gitignore-check <root>`. It lists the
plugin's own working-state files (the audit ledger and `.wp-audit/` reports, the local secrets
override, manifest backups) that git would commit; exit `4` means some are missing, and exit `1` that git could not be asked: quote its line and go on. Do not edit `.gitignore` yourself.
The sole exception is those plugin-owned entries, and only after the operator says yes to a single AskUserQuestion (default yes) that names the
exact lines. Never add or reorder anything else in the file.

Then offer one optional follow-up, once: "Publish this site to a git remote?" Default **no**, and
nothing below runs unless the operator says yes. Publishing from a scratch copy (Step 6) never
touches the site's own `.gitignore`. If the operator instead wants the site folder itself under
git, with core included as the team's convention for adopted sites, that is Step 6b.

## Step 6 (opt-in): Publish to a git remote

Only when the operator answered yes at Step 5. The site folder stays what it is — **not a
repository** — unless the operator asks for that separately. Everything is built in a scratch
working copy.

**1. Ask** (AskUserQuestion, one round; confirm the summary before any push):

- **Remote URL** (SSH). The web host and the SSH host may differ (`gitlab.example.com` in the
  browser, `git.example.com` over SSH), so test the URL before anything else:
  `git ls-remote <url>`. Failure stops the step with git's message.
- **What to include.** Default: WordPress core, the theme(s) in `code_scope.editable`, and own
  plugins / mu-plugins the operator lists explicitly. **Never** `wp-content/uploads`, `wp-config.php`,
  `.htaccess` or `.env`, whatever the operator answers.
- **Branch layout.** Default `dev` + `master`.
- **Does the remote already have commits?** `git ls-remote --heads` answers it. GitLab creates
  `main` with a README: either build on top of it, or rename `main` to `master` (push `master`;
  the default branch and its protection must then be changed in the web UI before `main` can be
  deleted — a push that deletes the default branch is rejected by a pre-receive hook, so do not
  try it).

**2. Build in a scratch copy.** `git clone <url> "$(mktemp -d)/pub"`, then copy only the
whitelisted paths in with `rsync` (never `--delete` outside them).

`rsync` filter rules are **first match wins**. Put every `--exclude` before any `--include`:
an `--include='/*.php'` placed ahead of `--exclude='/wp-config*'` once copied `wp-config.php`
(database credentials and salts); the glob also keeps `wp-config-staging.php` and `wp-config.php.bak` out into the working copy. Also exclude tool artifacts:
`.codebase-memory`, `.claude`, `.playwright-mcp`, `*.log`.

**3. Write the whitelist `.gitignore` and `.gitattributes` in the copy.** Pattern, one
`!` pair per theme and plugin:

```gitignore
/wp-content/*
!/wp-content/themes/
/wp-content/themes/*
!/wp-content/themes/<theme>/
!/wp-content/plugins/
/wp-content/plugins/*
!/wp-content/plugins/<own-plugin>/
!/wp-content/mu-plugins/
/wp-config*
.htaccess
.env
*.log
```

`.gitattributes` holds one line, `* -text`, so line endings stay byte-identical to the server.
Without it git warns about CRLF to LF on hundreds of theme and core files, and a later deploy
rewrites them.

**4. Guards, before every commit.** Stage with `git add -A`, then:

- `git ls-files | grep -E '(^|/)wp-config'` must print nothing, so a variant such as
  `wp-config-staging.php` or `wp-config.php.bak` stops the step too. Anything else stops the step.
- Secret scan of the staged files (`git diff --cached`): API keys, passwords, tokens
  (`AKIA`, `sk_live_`, `ghp_`, `password\s*=`, `secret`, `token` assignments,
  `DB_PASSWORD|DB_USER|(AUTH|SECURE_AUTH|LOGGED_IN|NONCE)_(KEY|SALT)`) and local
  hostnames (`*.local`, `*.test`, `localhost`). Show hits and stop; the operator decides.

**5. Push** both branches, and report each branch's SHA (`git rev-parse <branch>`).

**6. Record it** so later pushes reuse the same whitelist, in `.wp-create.json` under a
`git_publish` key (remote URL, branches, `include` paths); no credentials:

```bash
node -e 'const f=process.argv[1],m=JSON.parse(require("fs").readFileSync(f));m.git_publish={remote:process.argv[2],branches:["dev","master"],include:process.argv[3].split(",")};require("fs").writeFileSync(f,JSON.stringify(m,null,2)+"\n")' \
  '${PROJECT_PATH}/.wp-create.json' '<url>' '<path>,<path>'
```

On a later run, if `git_publish` exists, offer to reuse it instead of asking again, and run the
same guards.

## Step 6b (opt-in): Put the site root under git in place

Only when the operator asks for the site folder itself to become the repository. Default **no**.
This is the one place the site's `.gitignore` is written, and only through
`wp-config.mjs git-init`, which refuses when the root already is a repository or sits inside one.

**The team pushes one branch per site, the one the operator names (usually `dev`).** A second
branch such as `master` is never created or pushed implicitly; if the operator wants it, they
ask for it in a separate step. Ask (AskUserQuestion, one round): the remote URL (test it with
`git ls-remote <url>`), and the branch, with no default pre-selected other than `dev`.

1. **Plan, writes nothing:**
   `node ${CLAUDE_PLUGIN_ROOT}/bin/wp-config.mjs git-init <root> --branch=<b> --remote=<url> --dry-run`
   lists the `.gitignore` rules to add. They come from `${CLAUDE_PLUGIN_ROOT}/templates/git/wordpress.gitignore`
   (wp-config, uploads, cache/upgrade/backup/maintenance dirs, `*.sql`, `*.sql.gz`, `*.zip`, `*.log`,
   `.htaccess` and `.user.ini`, which differ per server and are rewritten by WordPress) plus every
   `TOOL_STATE_PATHS` entry, merged into an existing `.gitignore` without duplicates. Show the list.
2. **Init and summary:** the same command without `--dry-run` writes the `.gitignore`, runs
   `git init -b <b>`, adds `origin`, then prints the file count, the top-level directories, files
   above 5 MB (`--large-mb=<n>`) and any secret-looking file (`wp-config*` backups, `.env`, keys).
   It stages nothing. Exit `4` means secret-looking files: extend the `.gitignore` and run
   `git -C <root> ls-files -o --exclude-standard` again before going on. Stop and show the summary.
3. **Commit, only after the operator confirms the summary:** `... --branch=<b> --remote=<url> --commit`
   (refuses a staged secret-looking file and resets the index).
4. **Push, only after an explicit yes to the printed command:** `... --push --yes` pushes
   `refs/heads/<b>` only. Run `--push` without `--yes` first: it prints the command and refuses.
   Never run `git push --all`, `--mirror` or a push of any other branch.

## What an adopted manifest changes downstream

| Key | Read by | Effect |
|---|---|---|
| `origin: "adopted"` | `/wp-audit`, `/wp-debug`, `/wp-clone`, every builder | the site is registered, but no theme was scaffolded. The builders (`/wp-init`, `/wp-section`, `/wp-seed`, `/wp-yolo`, `/wp-header`, `/wp-footer`, `/wp-page`, `/wp-cpt`, `/wp-settings`, `/wp-tailwind-migrate`, `/wp-cinematic-init`, `/wp-cinematic-scene`, `/wp-cinematic-seed`) assume a starter theme, so each runs `wp-config.mjs require-origin` first and stops with exit `5`; `--force-adopted` overrides it on purpose |
| `code_scope.editable` | `/wp-audit` agents and fix phase | the only paths a fix may edit |
| `code_scope.read_only` | `/wp-audit` agents | audited and reported with `Fix: manual`, `Owner: manual`. Never edited |
| `code_scope.external` | `/wp-audit` agents and fix phase | own plugins maintained in another repo and copied into the site: audited and reported with `Fix: manual`, `Owner: <repo>`; never edited in the site copy. Optional; entries are a path or `{ path, repo, install }`. Detection cannot know it: the operator marks one with `wp-config.mjs code-scope '${PROJECT_PATH}' external <path> [--repo=<repo>] [--install=<how>]` (`editable` or `read_only` moves it back, `--unset` drops it) |
| `code_home` | `/wp-audit` fix phase | where hook-based fixes are written when the site has no editable theme or plugin of its own; read with `wp-config.mjs get code_home.kind` and `get code_home.path` |
| `plugins.intentionally_inactive` | `wp-config.mjs drift` and `refresh` | plugins kept deactivated on purpose (a security plugin turned off on a local copy only): not drift, kept in `plugins.installed` and in `stack` (a known stack plugin there also puts its key in `stack_inactive_locally`, so audits treat it as owned but inactive here). Record with `wp-config.mjs keep-inactive '${PROJECT_PATH}' <slug>` (`--unset` to undo) |
| `git_publish` | `/wp-adopt` Step 6 | remote, branches and included paths of an earlier publish, reused by the next one; absent unless the operator opted in |
| `stack.*` | `/wp-audit` Steps 4, 5, 6 and 9 | no offer to install Rank Math or AIOS when another plugin owns SEO or security |
| `i18n strategy: none` | `/wp-audit` Step 2.5c | recorded as detected, not asked. `stack.multilingual` names the plugin |
