---
description: Contributor workflow for the plugin itself — scaffold a command/agent/skill with its check and doc rows, review a skill against the authoring best practices, verify the repo, or open the PR in the house format
allowed-tools: Read, Write, Edit, Grep, Glob, Bash, Agent
argument-hint: "<new|review|check|pr|release> [type] [name] [--title \"...\"] [--base <branch>]"
---

# WP Contribute — Working on the Plugin Itself

This command operates on **this repository**, not on a user's WordPress project. Everything
below assumes the working directory is the plugin root (it contains `.claude-plugin/`).

**Required skill:** read `${CLAUDE_PLUGIN_ROOT}/skills/wp-contributing/SKILL.md` before doing
anything. It owns the layer rules, the grep-gate test style and the frontmatter contracts that
every step here assumes.

## Step 1: Parse arguments

`$ARGUMENTS` starts with a subcommand:

| Subcommand | Form |
|---|---|
| `new` | `/wp-contribute new <command\|agent\|skill\|check> <name>` |
| `review` | `/wp-contribute review <skill-name>` |
| `check` | `/wp-contribute check` |
| `pr` | `/wp-contribute pr [--title "..."]` |
| `release` | `/wp-contribute release [major\|minor\|patch]` — maintainers |

With no subcommand, print the table above and exit 0.

Confirm the working directory is the plugin root:

```bash
[ -d .claude-plugin ] && [ -d commands ] && [ -d tests/checks ]
```

If not, stop: "Not in the claude-wp-builder repository root. This command edits the plugin
itself — to build a WordPress site, use `/wp-init` and `/wp-yolo`."

---

## Step 2 — `new`: scaffold a layer file with everything it needs

The point of this subcommand is that a new capability is **never one file**. Emit all of it,
so the PR cannot arrive with the check or the doc row missing.

### `new command <name>`

1. `commands/<name>.md` — frontmatter carrying `description`, `allowed-tools` and
   `argument-hint` (add `Agent` to `allowed-tools` only if it will dispatch subagents), then
   numbered `## Step N:` sections. The first step parses `$ARGUMENTS`; the second reads the
   project's `.claude/CLAUDE.md` for prefix, theme slug, languages, template and
   `i18n strategy`, and tells the user to run `/wp-init` first when it is missing.
2. `tests/checks/<name>.sh` — a grep gate in the house style: a comment naming the contract it
   protects, `set -euo pipefail`, `cd "$(dirname "${0}")/../.."`, a `fail()` helper, assertions,
   `echo PASS`. Make it executable.
3. A row in the README Commands Reference table (Command · Path · Required? · Description).
4. An entry in `docs/commands.md`, and a step in `docs/workflows.md` if it belongs to a build
   path (A `/wp-yolo`, B step-by-step, C cinematic).
5. A `changes/<slug>.added.md` fragment (format in `changes/README.md`).

**Do not write the command's body from a template.** Read the closest existing command
(`commands/wp-section.md` for a builder, `commands/wp-audit.md` for a flag-driven one) and
follow its shape. A generic scaffold is exactly the unreviewed-AI-output shape reviewers reject.

### `new agent <name>`

`agents/<name>.md` with frontmatter `name`, `description`, `tools` (in the order
`Read, Write, Edit, Grep, Glob, Bash`) and `model` — the cost tier: `opus` for planning and
analysis, `sonnet` for code authoring and judgment audits, `haiku` for mechanical WP-CLI work.
The body **must** open with the "First Action (MANDATORY)" block that reads the project's
`.claude/CLAUDE.md`. Add the agent to the README agents table. `tests/checks/model-routing.sh`
enforces the tier, so a missing `model:` fails the suite.

### `new skill <name>`

A new skill is not done until it passes both gates and the review.

1. Read the two closest existing skills and follow their shape. Skills inform; they never act:
   if what you are writing tells an agent to *run* a procedure end to end, it belongs in an
   agent, or it is an action skill that needs a runner command.
2. `skills/<name>/SKILL.md` with frontmatter `name` (the directory name), `description` and
   `user-invocable: false`. The description says what the skill does, in the third person,
   and ends with "Use when …" naming the agents, commands or project setting that call for it
   — it is the only text Claude reads before loading the skill. One line, under 1,024
   characters, no angle brackets; quote it if it must contain `: `.
3. Write the body as the overview an agent needs on every run, under 500 lines. Templates, long
   samples and catalogs go in `skills/<name>/references/`, each named in SKILL.md with a "read
   when" line; a reference over 100 lines opens with a `## Contents` list. Name every bundled
   script and say whether to run it.
4. Run the mechanical gates, fix every line they print for this skill, and run them again until
   both pass:

   ```bash
   bash tests/checks/skill-authoring.sh && bash tests/checks/frontmatter-yaml.sh
   ```

5. Run Step 2b (`review <name>`) and resolve what it returns.
6. A row in the README skills table, a check under `tests/checks/` pinning the contract
   wording, and a `changes/<slug>.added.md` fragment.

---

## Step 2b — `review <skill-name>`: the review the gates cannot do

`review` reviews a **skill** against the authoring best practices. It does not review a diff,
and it is not the pre-push review: that is the OCR step in Step 4.

The gates prove the skill loads and is shaped right. They cannot tell whether its description
would be chosen for the right requests, whether it explains what Claude already knows, or
whether a fragile write is left to improvisation. That is a review, and it runs on any skill,
new or old.

1. Run the two gates from step 4 above. A red gate is fixed first: there is no point judging
   a skill that does not load.
2. Dispatch **one** fresh subagent (`general-purpose`, `model: sonnet`) — fresh, because the author's own
   context fills exactly the gaps the written skill leaves:

   > Review the skill at `skills/<name>/` against
   > `skills/wp-contributing/references/skill-review.md`. Read that file first, then every
   > file in the skill directory. Return the report in the format it specifies. Edit nothing.

3. Fix every **must** finding and every **should** finding you agree with, re-run the gates,
   and review again with a new subagent. Stop at `PASS`, or after three rounds.
4. A finding you decline is not dropped: list it with the reason in the PR body under
   "Skill review", along with the final verdict.

### `new check <name>`

`tests/checks/<name>.sh` alone, for a contract that already exists but is unprotected. Start
the comment with the defect it would have caught — what shipped, what it cost. An assertion
that would still pass with the contract sentence deleted protects nothing; assert both
directions where a wrong old form once existed.

---

## Step 3 — `check`: verify the repository

Run both gates and report them together:

```bash
for f in tests/checks/*.sh; do bash "$f" || echo "FAILED: $f"; done
bash bin/doc-sync-check.sh
```

`bin/doc-sync-check.sh` asserts what the greps cannot: every command has a README row and a
`docs/commands.md` entry, every documented command exists, every agent and skill is listed,
frontmatter is present per layer, the four version references agree, and a `changes/` fragment was added
when `commands/`, `agents/`, `skills/`, `starter-theme/` or `bin/` did.

Report each failure with the file and the one-line fix. Do not "fix" a failing check by
loosening its assertion — that is the failure mode the check exists to prevent.

---

## Step 4 — `pr`: open it in the house format

1. **Refuse on `main`.** Create a branch first: `feat/…`, `fix/…`, `docs/…`, `chore/…`.
2. Re-run Step 3. A red suite stops here. If the branch adds or changes anything under
   `skills/`, run Step 2b for each skill it touches; a `FIX` verdict stops here too.
3. Confirm the contributor checklist: new behavior has a check · `changes/` fragment
   (never a `CHANGELOG.md` edit) · README and `docs/` updated · **no version bump** (maintainer-only, and a bump in a
   PR conflicts at release).
4. Commit with a Conventional Commits subject in English — `feat:`, `fix:`, `docs:`, `chore:`,
   `refactor:` — and **no AI attribution**: no `Co-Authored-By`, no "Generated with", nothing
   naming the tool. The body says what was wrong before, not just what changed.
5. **Before the push, review the diff with OCR.** Run the `ocr-review` skill (the `ocr` CLI in
   delegated mode) over the branch diff against `main` and resolve what it reports. CI reviews
   every PR with OCR (`.github/workflows/ocr-review.yml`); running it first means the bot finds
   nothing new. If `ocr` is not installed, stop and say so — do not install it.
6. Push over SSH with `git push -u origin <branch>` (not `gh`).
7. Create the PR with `env -u GH_TOKEN gh pr create`, body in English:

```
## Summary
What was wrong, and what this changes.

## Changes
- one bullet per file or behavior

## Testing
Which checks, which real WordPress project, what you verified by hand.
A skill change adds "Skill review": the verdict, and any finding declined with its reason.

## Checklist
- [ ] Tested against a real WordPress project
- [ ] New behavior has a check in tests/checks/
- [ ] changes/ fragment added
- [ ] README / docs updated
- [ ] No version bump
```

**Stacked PRs.** When the work depends on another open PR, set that PR's branch as the base
(`--base <branch>`) and say so in the summary — do not target `main` with a diff that contains
someone else's unmerged work.

---

## Step 5 — `release`: maintainers only

Refuse unless the working tree is clean, the branch is `main`, `main` is up to date with
`origin`, and Step 3 is green.

1. Determine the bump from what merged since the last tag (`git log --oneline vX.Y.Z..HEAD`):
   a new command, agent or skill → minor; fixes and docs → patch; a changed contract that
   users' projects depend on → major. State the choice and why before applying it.
2. Cut a `release/X.Y.Z` branch from the up-to-date `main` and run
   `bash bin/release.sh X.Y.Z`. It bumps **all four** version references together
   (`.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json` twice, `metadata.version`
   and the plugin entry, and the README badge) and runs `bin/changelog-release.sh`, which compiles
   `changes/` into a `## [X.Y.Z] - YYYY-MM-DD` block below `## [Unreleased]` and deletes the
   fragments, leaving `[Unreleased]` empty: never rename it. A refusal says why and changes
   nothing: fix the cause, never bump by hand around it.
3. **Read every merged PR since the last tag** and add entries to the new block for any that
   landed without a fragment.
4. **Reconcile `BACKLOG.md`** against what this release ships and set its
   `**Reconciled** on <Month D, YYYY>` line to today. `tests/checks/backlog-freshness.sh` fails
   as soon as the new release heading is dated after that line, so skipping this step cuts a
   release whose own suite is red.
5. **Re-run Step 3.** The version and backlog checks can only go red after steps 2-4. A
   `FAILED:` line or a red doc-sync stops here: fix it and run Step 3 again until both pass.
6. Commit the bump (`git commit -am "chore(release): vX.Y.Z"`) on the `release/X.Y.Z` branch,
   push that branch over SSH and open the version PR (never push to `main` directly). There is no release workflow in
   CI: merging the PR creates neither the tag nor the release.
7. After the merge, from the merge commit on `main`, publish the tag and the release by hand:

   ```bash
   git tag -a vX.Y.Z <merge-sha> -m "vX.Y.Z" && git push origin vX.Y.Z
   env -u GH_TOKEN gh release create vX.Y.Z --verify-tag --title vX.Y.Z \
     --notes-file <the X.Y.Z section of CHANGELOG.md> --latest
   ```
8. **Verify**: the release is published and not a draft; the tag resolves on the remote; and
   the raw `.claude-plugin/*.json` served from GitHub carry the new version — that is what a
   user's install reads. The GitHub release is the artifact: verify all three by hand.
9. Delete the merged head branch, and check whether older branches can go too.

## Step 6: Report

Print what was created or verified, one path per line, then the exact next command — for
`new`, that is `/wp-contribute check`; for `review`, the findings table and verdict; for `check`, either `/wp-contribute pr` or the list of
failures; for `pr`, the PR URL.
