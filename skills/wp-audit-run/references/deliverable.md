# /wp-audit — Step 8.5

`commands/wp-audit.md` sends the run here at Step 8.5. Follow it in order; nothing in it is optional background.

## Contents

- Every finding says who applies it
- Render it
- The report goes out before anything is fixed

The console report from Step 8 is for whoever ran the audit. It is gone when the scrollback is,
and `.wp-audit-findings.json` is a working file — nobody hands a client a JSON array of
check ids. When `--report` is given, or the run is report-only (Step 1 defaults `--report`
to `both` there), this step writes the same run as documents.

### Every finding says who applies it

Before rendering, assign each finding one of four owners. This is not a label for the
report; it is the answer to "how much of this can you do, and how much is mine?", and it is
the one question the counts cannot answer.

| Owner | What it is | Where it ends up |
|---|---|---|
| `code` | a file in the theme — CSS, `functions.php`, a template | **travels with the commit** |
| `setting` | a WordPress option, a plugin's configuration, a server rule (HTTPS, redirects, `.htaccess`) | applied with WP-CLI on the local clone, and **does not travel with the commit** |
| `content` | a text somebody has to write or decide — a title, a description, an `alt` | a person writes it; you may propose the text |
| `manual` | human judgment or an external tool | never automated |

**`setting` is the one that gets lost, and it is why the four exist rather than two.** A
`$WP option update` run against a local clone changes that clone's database and nothing
else. The commit carries no trace of it, the staging panel has no WP-CLI, and the next
deploy looks identical to the audit that "fixed" it. Every `setting` row is therefore a
step to repeat wherever the site is deployed, and the report says so in those words.

An owner comes from what the fix touches, never from whether the audit can do it: a fix
this run applies automatically is still a `setting` if it wrote to the database.

**Every agent reports its own owner** — the dispatch prompt in Step 6 asks for it, so this
step reads the field rather than classifying ~250 check codes at report time. When a finding
arrives without one, derive it from what its fix touches, and the category tells you where
to look first:

| Category | Almost always | The exceptions worth checking |
|---|---|---|
| `SEC-*` | `setting` — wp-config constants, `.htaccess`, AIOS options, file permissions | escaping and `$wpdb->prepare` in a template are `code` |
| `SEO-*` | `setting` — Rank Math options, permalinks, sitemap | hardcoded `<title>`/meta in a template are `code`; a missing description or a title to rewrite is `content` |
| `A11Y-*` | `code` — templates, CSS, ARIA | `alt` text and link text somebody has to write are `content` |
| `PERF-*` | `code` — enqueues, image attributes, `inc/performance.php` | object cache, autoload options, revisions, OPcache are `setting` |
| `WP-*` | `code` — it is the theme's own source by definition | — |
| `GEO-*` | `code` — `inc/agentic.php` and the surfaces it generates | the robots AI policy and anything written to an option are `setting`; trust-anchor prose is `content` |
| `UX-*` | read it from `skills/wp-audit-ux-standards/SKILL.md`, which gives an owner per criterion | — |
| `STORE-*` | read it from the catalog in `agents/wp-audit-store.md`, which gives an owner per check | — |

The table is a starting point, not the answer. **Ask what the fix writes to**: a file in the
theme is `code`, a row in the database or a server rule is `setting`, a sentence a person
must compose is `content`, a judgement is `manual`.

### Render it

```bash
${CLAUDE_PLUGIN_ROOT}/bin/audit-report.mjs --run <run.json> --agents <out>/agents \
  --format <md|html|both> --reconcile
```

`--reconcile` also moves the finding ledger by what this run measured (Step 7.5). Pass it once
per audit run, and leave it out when the run covered fewer pages than the last one (`ledger.md`).

`--agents` reads the agents' report files (`<out>/agents/*.json`, Step 6) and builds the
findings and the `unmeasured` list from them, so `<run.json>` carries only the metadata below
(`site`, `date`, `tier`, `categories`, `notes`) and no one writes a script to assemble it. The
normalizer accepts the key aliases agents drift into (`code`, `id`, `check_id` for `check`;
`owner` for `ownership`; `title`, `description` for `message`; `fix: auto|manual` for
`auto_fixable`; `rootCause` for `root_cause`; severity `ERROR` or lowercase), and it exits `1`
naming any finding with no id, an id that is in no catalog, or a check reported both as a
finding and as a pass. The alias list is documented once, in `wp-audit-standards`.

**`--lang` is optional.** It defaults to the manifest's `languages.primary` when that is `es`
or `en`, else `en`; the renderer reads `.wp-create.json` from the working directory, or from
`--site-root <dir>`. Pass `--lang` only to override. A Spanish site used to get an English
report because the default ignored the project.

**Where it writes.** The directory is, in order: `--out <dir>`, the `WP_AUDIT_OUT_DIR`
environment variable, the manifest's `audit.out_dir`, then `<audits root>/<site>/results` when
an audits root is configured (the `WP_AUDITS_ROOT` environment variable, or the manifest's
`audit.audits_root`; `<site>` is the manifest's `project.slug`), then `.wp-audit`. With no audits
root configured the last default is unchanged. Set the audits root once and every site's report
lands in its own `results` folder, instead of wherever the working directory happened to be. If it falls inside a
git work tree and is not ignored, the renderer warns on one line; run
`wp-config.mjs gitignore-check <site-root>` and offer to ignore it (see `ledger.md`). The
renderer compares against the newest sidecar **in that directory**, so changing the directory
between runs starts a new baseline: keep one directory per site. Always print the absolute
path of every file generated; the renderer prints them, relay them as written.

Write `<run.json>` first, into the session's scratch directory rather than the project —
it is an argument, not an artifact:

```json
{
  "site": "<project name>",
  "date": "<YYYY-MM-DD>",
  "tier": "<the same label Step 3 printed>",
  "categories": ["security", "seo", "usability"],
  "notes": ["<scope and coverage: what was audited, against which environment, what was left out and why>"],
  "findings": [
    {
      "check": "SEC-036",
      "resource": "wp_options.siteurl",
      "severity": "CRITICAL",
      "ownership": "setting",
      "category": "security",
      "page": null,
      "message": "Development host in siteurl",
      "fix": "$WP option update siteurl https://…",
      "evidence": "$WP option get siteurl"
    }
  ],
  "unmeasured": [
    { "check": "PERF-LCP", "reason": "no browser tool and no suite — Tier 3 never ran" }
  ]
}
```

`notes` is optional free text for what the findings cannot say: the environment audited, what
was out of scope or skipped and why, which numbers come from a local clone. It is a string or
an array of strings, each a paragraph (a paragraph whose lines all start with `- ` renders as a
list). The renderer prints it as "Scope and coverage" (`Alcance y cobertura` with `--lang es`)
in the Markdown and the HTML, and keeps it in the sidecar. `--notes <file>` adds the paragraphs
of a plain-text file after the run's own, so nobody edits the generated report by hand to add
this section. An agent's `scope_notes` and `vendor_notes` are added to it. An agent's `notes` are not: they are written
for you, so the render lists them in the console and keeps them in the sidecar as `agent_notes`. When
the reader needs one, add it with `--rerender --notes <file>`, in the report's language. It stays
in the sidecar (`added_notes`) for later renders, and another `--rerender --notes` replaces it: keep
everything you added in one file.

`check`, `severity`, `ownership` and `message` are required on every finding: the renderer
**refuses a finding with no `ownership`** and exits `1` naming it, because a plan whose last
column is blank is the plan this step exists to replace. `design_impact` (`true` or `false`, default `false`) marks a fix that could change how the site
renders; the report tags those rows, and Step 9 never applies them without asking. `severity` is `CRITICAL`, `WARNING`
or `INFO` and nothing else: a GEO finding graded `ERROR` is written `CRITICAL`. `page` is the page a page-level finding is about and
`null` otherwise. An `UNVERIFIED` finding from Step 6.9 is **not** a finding here: it was
never measured, so it goes in `unmeasured` with the command that would settle it.

**With `--suite`, do not hand-merge.** Step 6.5 wrote a run file of its own; pass it:

```bash
${CLAUDE_PLUGIN_ROOT}/bin/audit-report.mjs --run <agents.json> \
  --merge .wp-audit/suite/results/run.json --format both --lang <en|es>
```

The renderer applies Step 7's second rule — same `check` **and** same `resource` keeps the
measured one, notes the superseded source in its evidence — which the dated sidecar keeps —
and prints how many collided.
Rendering the two separately instead would split one audit across two documents and two
baselines.

| Exit | Meaning |
|---|---|
| `0` | documents written — print the paths. A run with no findings is written too: the report says nothing was found, and its sidecar is the baseline the next audit diffs against |
| `1` | the run file is unusable, or a finding is incomplete — fix the run file and re-run |
| `3` | crash — report it and continue to Step 9 |

It writes `.wp-audit/informe-<AAAA-MM-DD>.md`, `.html`, and a machine sidecar `.json`.
The Markdown is for working and versioning; the HTML is a single self-contained file that
opens with a double click, forwards as an attachment and prints to PDF from the browser.
Hand over both and say which is which.

**The sidecar is what makes the next report comparable.** The renderer diffs this run
against the newest earlier sidecar and opens the document with resolved / new / still
failing, by finding identity rather than by count. A previous finding counts as resolved
only if this run measured its check: one listed in `unmeasured`, or in a category the run's
`categories` leaves out, is shown as "Not re-measured" and stays in the baseline. It never parses its own Markdown back:
a report edited by hand would otherwise change what the next comparison claims happened.
A second run on the same day keeps the first: the renderer moves the earlier set to
`informe-<AAAA-MM-DD>-<HHMM>.*` before writing, and diffs against it.
The ledger and the sidecar are different records and both stay — the ledger is the
project's running history of every finding ever seen, a sidecar is one dated snapshot.

### Changing the report after the fact

A report is never edited by hand: not to add a "fixes applied" section, not to remove a
finding the client declined. The sidecar is what the next run compares against, and a
hand-edited document silently disagrees with it. Record the decision in the ledger
(`audit-report.mjs --accept ... --reason`, `--mark-fixed ... --evidence`, see `ledger.md`)
and run `audit-report.mjs --rerender`: it rebuilds the newest `.md`/`.html` from its sidecar
and the ledger, lists accepted findings and fixes awaiting verification in their own sections,
leaves them out of the headline counts and the plan, and adds a note that no check re-ran.
`--summary [--json]` prints the counts by status and severity.

### The report goes out before anything is fixed

Run this step before Step 9, always, including when the user has already said to fix
everything. The dated report is the baseline the next audit measures against, so a run
that fixes first has no before to compare with, and the user cannot choose what gets
touched in their site without seeing the whole of it. Step 9 then works from the plan this
step wrote: tell the user how many rows are `code`, how many are `setting`, `content` and
`manual`, and that you can apply the first two and not the last two.
