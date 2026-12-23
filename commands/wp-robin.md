---
description: Runner for the wp-robin skill — installs, configures and unsticks Robin Image Optimizer on a target WordPress root
allowed-tools: Read, Grep, Glob, Bash, AskUserQuestion
argument-hint: "[/path/to/wordpress]"
---

# WP Robin — Runner for the `wp-robin` Skill

This command is a **runner**, nothing more. `skills/wp-robin/SKILL.md` is the source of truth
for what fixing Robin Image Optimizer involves — the settings it applies, the queue repair,
the webp generation, the troubleshooting table. This command dispatches that skill and its
bundled script; it does not restate the procedure.
**Dispatch, never reimplement**: a second copy of the steps here is a second thing to keep
correct, and it will diverge from the skill the first time the skill is fixed.

It exists because the skill is `user-invocable: false` — as every skill in this plugin is —
so a user cannot reach it by typing its name. Skills inform; commands act. This is the command.

## Step 0: Parse Arguments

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

`$ARGUMENTS` is optional and holds at most one value:

| Argument | Required | Description |
|----------|----------|-------------|
| `<wp-root>` | no | Absolute path to the WordPress root — the directory holding `wp-config.php` (e.g. `/path/to/wordpress`) |

**Resolution order for the target root:**

1. The path given in `$ARGUMENTS`, if any.
2. `wp_cli.path` or the path inside `wp_cli.wrapper` in `.wp-create.json`, when that file
   exists in the project root:
   ```bash
   cat .wp-create.json
   ```
3. Otherwise mark the target as auto-detected; Step 3 must confirm a concrete directory
   containing `wp-config.php` before running, or stop and ask for an explicit root.

If a path was given or resolved, verify it before doing anything else:

```bash
test -f "<wp-root>/wp-config.php" && echo OK
```

If that fails, stop: "`<wp-root>` is not a WordPress root — no `wp-config.php` there. Pass the
directory that contains `wp-config.php`."

## Step 1: Read the Skill

Read `${CLAUDE_PLUGIN_ROOT}/skills/wp-robin/SKILL.md` in full before running anything. It
carries the requirements (a MySQL/MariaDB client, the `php` CLI, one of ImageMagick / `cwebp` /
PHP GD, and optionally WP-CLI), the settings the script applies, what the output means, and the
troubleshooting table you will need in Step 4. Do not summarise it back to the user — run it.

## Step 2: Check Requirements

The script reports its own missing pieces, but checking first turns a mid-run abort into a
one-line message:

```bash
bash -c "command -v mariadb || command -v mysql"
bash -c "command -v php"
bash -c "command -v magick || command -v convert || command -v cwebp || php -r 'if (function_exists(\"imagewebp\")) { echo \"gd\"; exit 0; } exit 1;'"
```

If no database client or no `php` is found, stop and say so. If no webp converter is found, report the
install line from the skill's troubleshooting table for the user's package manager and ask
whether to continue anyway (the queue repair still works; only webp generation is skipped).

## Step 3: Run the Fix

Run the skill's bundled script. It is the implementation — do not inline its logic here.

With an explicit target root:

```bash
bash -c 'WP_ROOT="${1}" bash "${CLAUDE_PLUGIN_ROOT}/skills/wp-robin/scripts/robin-fix.sh"' _ "<wp-root>"
```

With auto-detection (no root resolved in Step 0), first confirm the current directory or an
ancestor contains `wp-config.php` and ask the user to confirm that target. If it cannot be
confirmed, stop and ask for an explicit root; do not run the script.

After confirmation, pass the confirmed target as `WP_ROOT` and run:

```bash
bash -c 'WP_ROOT="${1}" bash "${CLAUDE_PLUGIN_ROOT}/skills/wp-robin/scripts/robin-fix.sh"' _ "<confirmed-root>"
```

The script is long-running on a large Media Library. Let it finish and keep its full output —
it reports every step, and Step 4 reads that output rather than re-deriving the state.

### Step 3.5: Git ignore for what Robin writes

After a successful run, if the target is a git work tree, run
`node ${CLAUDE_PLUGIN_ROOT}/bin/wp-config.mjs gitignore-check <wp-root>` (it reads
`TOOL_STATE_PATHS`, which includes Robin's runtime cache and test state under
`wp-content/plugins/robin-image-optimizer/`). Exit `4` means git would commit them: quote the
exact `missing:` rules in the report so the operator can add them. Exit `1` means git could not be
asked: quote its line in the report. Do not edit `.gitignore`
unless the operator says yes.

## Step 4: Report

Print the script's own summary, then interpret it against the skill:

- Plugin installed / activated, or the manual activation note when WP-CLI was absent.
- Settings applied, and which thumbnail sizes were discovered.
- Stuck items moved out of `processing`.
- Attachments registered, webp entries synced, and the final success / error / processing
  counts plus remaining orphans.

For anything non-zero in the error or orphan columns, quote the matching row of the skill's
troubleshooting table and the fix it names. Do not invent a fix that is not in the skill —
if the symptom is not covered there, say so and hand back the raw output.

Verify after optimizing, do not assume: fetch the home page, find the LCP/hero image (the
`fetchpriority="high"` or first above-the-fold `<img>` or `background-image`) and confirm its
file has a `.webp` sibling on disk and is delivered as WebP (`<picture>` or the `image-set()`).
A hero without a sibling is reported as a gap, since it is the image that decides LCP. If the
site returns images in AJAX HTML, say that `references/webp-delivery.md` covers it.

Close with the next command when one applies: `/wp-debug media` if uploads still misbehave,
`/wp-audit --performance` to re-check image weight on the built site.
