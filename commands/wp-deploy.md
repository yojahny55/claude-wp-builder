---
description: Ship a local site to staging or production in a fixed order — clone marks and payment settings kept out, the plan shown, key pages measured before and after, the host typed to confirm, and the way back ready
allowed-tools: Read, Bash, Grep, Glob, AskUserQuestion
argument-hint: "[project-path] --to=<environment> [--only=<scope>] [--dry-run]"
---

# /wp-deploy — ship a local site, one environment at a time

A local copy is made safe by changing it: `/wp-clone` turns indexing and the payment gateways off
and adds a must-use plugin that captures all mail, and `/wp-anonymize` replaces the customers. A
sync tool cannot tell those changes from your work. This command keeps them at home, and puts the
push between two measurements:

1. check the target, the commit and the clone marks
2. plan, and check the plan
3. measure the target's key pages
4. confirm, push
5. measure again, and stop on a regression

`bin/deploy.mjs` is the gate: it re-checks the plan at the moment of the push and refuses what
this file says it refuses. EnvSync moves the data; its rules are in the `wp-environments` skill,
`references/sync-environments.md`.

**Never run from `/wp-yolo`, nor from any other command.** The operator runs it, once per
environment.

## Step 1: Gate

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

On exit 3, name `/wp-adopt`: it registers an existing site, which can then be shipped.

`--to` names an entry of the manifest's `environments` with role `staging` or `prod`. Missing
flag: list the entries and ask. Missing entry: stop and print the `wp-config.mjs env-set` line for
it (`wp-environments` skill, section 8). Never guess a host, and never ask for a token in the chat.

## Step 2: Check the local side

```bash
bash -c 'node "${1}/bin/deploy.mjs" check "${2}" --env "${3}"' _ "${CLAUDE_PLUGIN_ROOT}" '${PROJECT_PATH}' '<env>'
```

It writes nothing. Report every line. Exit `1` (`deploy: blocked`) stops the run with its `fail`
lines; exit `2` means the site was not measured, which is never a pass.

- `warn staging` on a production deploy: say it, and ask whether to ship to staging first.
- `warn clone`: expected on a clone. Step 3 checks that none of it is in the plan.

On a site this plugin built, `/wp-finalize` must have passed on this commit: ask when it last ran,
and stop to run it when nobody knows. On an adopted site (`origin` is `adopted`) it does not apply;
say so.

**No `sync` in the environment** (code by git, a host's pipeline, a manual upload): skip Step 3,
and at Step 6 the operator ships it. Say what this command cannot see then: it never reads that
plan, so the clone marks of this step are theirs to keep out.

## Step 3: Plan, and check the plan

```bash
bash -c "$WP envsync status <env> --json"
```

Act on `next` before anything else: an unreachable target, an unfinished push or a missing
baseline is solved there, with the operator, not worked around. Then plan, with the operator's
`--only=<scope>` when they passed one:

```bash
bash -c "$WP envsync diff <env>"
```

Show its tables. Say in words what is easy to miss: every row under `CONFLICTS` is an edit that
will **not** travel, and what the plan deletes. Take the path in its `plan saved:` line and check it:

```bash
bash -c 'node "${1}/bin/deploy.mjs" check "${2}" --env "${3}" --plan "${4}"' _ "${CLAUDE_PLUGIN_ROOT}" '${PROJECT_PATH}' '<env>' '<plan saved path>'
```

| Line | Blocks when |
|---|---|
| `plan` | it goes to another environment or URL than the manifest's, or was made with `--mirror` or `--drop-tables` |
| `fresh` | first deploy only: the target already has content, whatever anyone says about it |
| `isolation` | it carries the mail-capture must-use plugin or its log |
| `customers` | database rows would leave a site that holds anonymized customers — no flag passes this one |
| `settings` | it carries indexing, coming soon, maintenance, Turnstile or payment settings |
| `plugins` | it turns a plugin off on the target |

Each `fail` line prints the `wp envsync env add … --add-exclude…` that keeps the thing out. That
changes the environment's own settings: show it, run it only when the operator agrees, then plan
again. `--allow-off <slugs>` is for a plugin the operator says, by name, should go off there.

With `--dry-run`, stop here and report.

**First deploy.** When `next.command` is `wp envsync push <env> --force --dry-run`, the target
looks like a fresh install. Ask the operator to confirm it is empty, plan with that command instead
of `diff` (the check counts the target's posts itself, and refuses a site with content: that one
needs a pull first), and tell them that local users replace the target's, so they will sign in with their
local credentials, and that the settings the `warn settings` line names need setting there after
the push. Never use `--mirror`.

## Step 4: Open the record and measure the target

```bash
D=$(bash -c 'node "${1}/bin/deploy.mjs" open "${2}" --env "${3}"' _ "${CLAUDE_PLUGIN_ROOT}" '${PROJECT_PATH}' '<env>')
```

`$D` is a private folder under `~/.wp-deploys/`, outside the project. Snapshot the key pages into
it — home, the main landing pages, one post or product, and on a store the shop, cart, checkout and
account pages, on the environment's URL:

```bash
node "${CLAUDE_PLUGIN_ROOT}/bin/canary.mjs" snapshot <url>... --out "$D/before.json"
```

On production, wrap it in the pacing gate:
`bash "${CLAUDE_PLUGIN_ROOT}/bin/prod-gate.sh" --prod <host> -- node "${CLAUDE_PLUGIN_ROOT}/bin/canary.mjs" snapshot …`.
Exit `2` means nothing was measured: say so, and ask before pushing with nothing to compare. A
first deploy has no before.

## Step 5: Confirm

Say, in full sentences, what will change and where: the target, the number of files, rows and
deletions, the plugins that turn on or off, and that visitors get a maintenance page meanwhile.

- **Staging:** `AskUserQuestion`, push or stop.
- **Production:** ask the operator to **type the target's host exactly**. Never fill it in for
  them, and never take "yes" instead. There is no flag that skips this.

## Step 6: Push

```bash
bash -c 'node "${1}/bin/deploy.mjs" push "${2}" --env "${3}" --plan "${4}" --dir "${5}" --confirm "${6}"' _ "${CLAUDE_PLUGIN_ROOT}" '${PROJECT_PATH}' '<env>' '<plan saved path>' "$D" '<host>'
```

Same `--allow-off` as Step 3; append ` --first` on a first deploy. A long push outlives the shell
timeout: run it in the background and wait for its exit. It checks everything again, applies that
plan and no other, and prints the job id.

A `refused:` line is reported verbatim. When EnvSync refuses the plan because something changed
here, go back to Step 3: never push a plan the operator has not seen. When the push did not
finish, read `status <env> --json` and report it; do not retry, unlock or roll back on your own.

**Without EnvSync**, tell the operator what to ship (the commit Step 2 printed) and wait until they
say it is done. When code goes by git and data by EnvSync, the code goes first.

## Step 7: Measure again

Purge the target's page cache when `environments.<env>.page_cache` names one you can reach;
otherwise tell the operator which one to purge, and wait. Then take `after.json` as in Step 4 and
compare:

```bash
node "${CLAUDE_PLUGIN_ROOT}/bin/canary.mjs" compare "$D/before.json" "$D/after.json"
```

Quote the table. After a first deploy there is nothing to compare: every page in `after.json` must
have a 2xx status and an `h1`, header and footer.

**A regression stops here.** Show the table and the way back, and ask. The rollback is never
automatic:

```bash
bash -c "$WP envsync rollback <env> --job=<job id> --yes"
```

It restores the rows and files that push touched, from a snapshot the target keeps for its last
three pushes and 14 days. It is not a full backup. Without EnvSync, the way back is the operator's.

Close the record with what happened, `ok`, `regression`, `rolled-back` or `aborted`:

```bash
node "${CLAUDE_PLUGIN_ROOT}/bin/deploy.mjs" close --dir "$D" --result <result>
```

Only `ok` on staging counts for the same commit's production deploy.

## Step 8: Report

- The target, the commit, the job id and the record folder.
- What did not travel: conflicts, rows skipped as changed meanwhile, and anything kept out.
- The page table, and warnings.
- Next: pull again before the next round of work; after staging, the production deploy; after
  production, `/wp-audit` on the live site, and `/wp-woo-launch` there for a store still hidden.
  Suggest them; start none.
