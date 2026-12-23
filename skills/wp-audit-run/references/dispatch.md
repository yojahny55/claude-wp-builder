# /wp-audit — Step 6

`commands/wp-audit.md` sends the run here at Step 6. Follow it in order; nothing in it is optional background.

## Contents

- What each agent is scoped to

For each agent, use this prompt template (adapt the category-specific instructions):

### What each agent is scoped to

"Audit the theme" was the whole scope, and it is not enough. The theme can be correct while
the defect lives in a plugin's option array, in postmeta, in what the web server serves before
PHP runs, or in the markup the two produce together. Those four surfaces are not the theme,
and until they were named, none of them had an owner — so every audit read the code, passed,
and said nothing about the layer the defect was actually in.

| Surface | Owner | Examples |
|---|---|---|
| theme source | every agent, per category | escaping, enqueues, template structure |
| plugin configuration and DB options | `wp-audit-seo` (SEO options), `wp-audit-security` (dev-host leakage, SEC-036; exposed MCP/OAuth REST routes, SEC-046) | Rank Math option values, site-name options |
| per-post meta coverage | `wp-audit-seo` | missing descriptions, focus keywords, canonical |
| rendered output | `wp-audit-seo` (head), `wp-audit-geo` (head, schema graph, DOM) | `og:site_name`, dangling schema `@id` |
| what the page does before the visitor answers the cookie notice | `wp-audit-security` (SEC-047, SEC-048, SEC-049), with the page list from Step 2.7 in its prompt | an analytics request on first load, a pixel cookie, a notice with no refuse button |
| the DNS of the domain the site's mail is sent from | `wp-audit-security` (SEC-050); the store's sender address itself is `wp-audit-store` (STORE-008) | a form whose messages land in spam because the domain has no SPF record |
| request handlers of vendor code, on an adopted site | `wp-audit-security` (SEC-051) | an AJAX action of a theme's companion plugin that any customer can call to change its settings |
| serving layer | `wp-audit-geo` (GEO-A26, GEO-A27) | a physical root file shadowing a theme rewrite, CDN path rewrites |
| the page a person sees | `wp-audit-ux` | a required mark that is not there, a link that 404s, 142 characters to a line, a logo that moves between templates |
| the store: its pages, cart and data | `wp-audit-store` (`site.commerce: woocommerce` only) | a checkout that 404s, no shipping method at the store's own address, an empty terms page, a production store in test mode |

An agent whose surface needs Tier 2 and does not have it reports those codes `UNMEASURED`,
never `PASS`. Say so in the prompt, so the agent does not quietly narrow its scope to the part
it can reach.

```
Audit the WordPress theme at <theme_path>, and the surfaces listed for your category in
"What each agent is scoped to" — the theme is where the code is, not where every defect is.

Project context:
- Function prefix: <prefix>
- Theme slug: <slug>
- Languages: <languages>
- Report language: <en|es, what `--report-lang` resolved to>. Write `scope_notes` in it.
- Industry: <industry>
- WP-CLI wrapper: <$WP or "not available">
- Quiet WP-CLI: <`${CLAUDE_PLUGIN_ROOT}/bin/wp-quiet.sh $WP`, or "not needed">
- Audit tier: <1|2|3>
- Browser measurement: <available|not available>
- Origin: <created|adopted>
- Editable code: <code_scope.editable, or the theme path when created>
- Read-only code: <code_scope.read_only, or "none" when created>
- External code (own code kept in another repo): <code_scope.external with each repo, or "none">
- Stack: <seo=… security=… fields=… multilingual=… builder=… cache=…, or "plugin defaults" when created>
- Site type (commerce): <site.commerce value — woocommerce|none>
- Store tier: <site.store_tier — catalog|store|full|unknown>
- Local clone: <yes|no>
- Audited scheme: <http|https, from the clone health preflight in Step 2.3; "n/a" when the host is not a local clone>. Request the audited host with this scheme only.
- Clone health: <ok|failed: diagnosis, page-based checks UNMEASURED>
- Clone-suppressed plugins: <clone_suppressed_plugins slugs, comma-separated, or "none">
- Parked drop-ins: <clone_parked_dropins files, comma-separated, or "none">
- Report-only: <yes|no>
- Must-run ids: <the category's exact catalog ids, from `${CLAUDE_PLUGIN_ROOT}/bin/audit-coverage.mjs --list <category>` (comma-separated)>
- Clone severity ceiling: <when `Local clone: yes`, "apply Step 2.3 'Local clone — severity ceiling'"; else "not a clone">
- Measurement split: clone-safe checks run on the clone; production-only checks need the confirmed public URL (Step 2.3, "Clone-safe versus production-only measurement")

**The must-run list is the contract, and it is exact.** Before dispatching each category, run
`${CLAUDE_PLUGIN_ROOT}/bin/audit-coverage.mjs --list <category>` and paste its output as
`Must-run ids`. Every id on it comes back in `checks_executed`, or as `N/A` with the reason
the site does not have the feature, or as `UNMEASURED` with one of the allowed reasons in
`status-vocabulary.md` ("Allowed UNMEASURED reasons"). "Not measured in this run", "not run",
"no browser measurement" and a missing reason are not reasons: Step 6.8 counts those ids as
missing and sends them back. Without the list an agent picks which checks to run, and a
category came back at 38 of 61 and cost two extra agents. A re-dispatch (Step 6.8) uses the
same line carrying only the missing ids. A shard (below) gets the full list and omits the ids
that are not about its surface; it does not report them `N/A`.

**One quiet wrapper for noisy sites.** When Step 2 or Step 3 saw a plugin print PHP notices or
deprecations into WP-CLI's stdout, pass `${CLAUDE_PLUGIN_ROOT}/bin/wp-quiet.sh $WP` as `Quiet
WP-CLI` and tell every agent to run `$WP` calls whose output it parses through it. It strips
the diagnostics from stdout, leaves stderr alone and keeps the exit code. An agent that builds
its own filter is writing the same thing nine times, differently. The wrapper is for the run:
it is never written into `.wp-create.json`.

**`Report-only: yes` means the audit writes nothing.** No agent deletes or sets a transient,
option, post or user, or activates or deactivates anything; it reads and measures. Where a read
would be stale (update transients), the agent reports the data's age, queries the source
directly, or reports `UNMEASURED`. A write found afterwards is a defect of the run, reported as
one.

**Only catalog codes, one finding per root cause.** An agent returns a finding only under a
code its category's catalog defines (Step 2.5d). A pattern with no code goes to the agent's
notes, not to the findings JSON, and shard-local labels are not codes. Hits sharing a root
cause are one finding before they are counted; Step 7's merge drops a finding whose code is
not in the catalog and names its agent, as it does for a finding with no evidence.

**Clone-safe checks are measured, not skipped.** When `Local clone: yes`, the agents measure
every clone-safe check from the Step 2.3 table on the clone, with the browser when
`Browser measurement: available`; only production-only checks wait for the public URL.

Step 2.3's clone suppression covers only the "deactivated"/"parked" finding for the items
above — nothing else about them is suppressed. A plugin listed under Clone-suppressed
plugins with a known vulnerability, an outdated version, or a hardcoded credential is still
a finding; only "this plugin is off because it is a clone" is already accounted for.

On an adopted site, audit every path in both code lists instead of <theme_path>. A finding
under a read-only path is always `Fix: manual`, `Owner: manual`, with a Method that works
around the vendor file (an override in editable code, a filter, a report upstream) and never
edits it. A finding under `code_scope.external` is `Fix: manual`, `Owner: <repo>` and its Method
is the change to make in that repo. A check that reads one plugin's options is `N/A (stack: <name>)` when the stack
names a different plugin for that concern.

Any check that requests many URLs of the site — links followed, heads rendered, pages
walked — follows "Link and page sweeps against a site" in
skills/wp-audit-standards/SKILL.md: at most 4 requests in flight, internal targets resolved
through ${CLAUDE_PLUGIN_ROOT}/skills/wp-cli-patterns/scripts/resolve-link-targets.php
before any HTTP, and ${CLAUDE_PLUGIN_ROOT}/bin/link-sweep.mjs for the rest. Never write a
crawler of your own. The local site shares its database and web server with every other
project on this machine.

Production host: <the public URL live checks use, or "none">. Gate dir: <scratch>/prod-gate. Export WP_AUDIT_PROD_HOST=<that host> for the guard below.
Production runs fail2ban, CrowdSec and ModSecurity, and other audit agents are running beside
you. Run every command that reaches the production host through the gate, with exactly the
arguments you would have used otherwise:
  WP_AUDIT_GATE_DIR=<gate dir> ${CLAUDE_PLUGIN_ROOT}/bin/prod-gate.sh [--delay 10] <host> -- <command>
Never send a request to that host any other way (no bare curl, wget or fetch, one-off checks included);
`prod-gate.sh --check-url <url>` exits 6 when a URL is that host and the call is not gated.
Use --delay 10 before readme, license, ?author=, the users REST route, xmlrpc or login.
Run sweeps against it with --concurrency 1 --delay-ms 1000 --stop-on-block and a --budget of at least one
second per link plus the timeout. Mark the host blocked on any of these:
  - a 429
  - a 403 carrying a WAF signature
  - ERR_CONNECTION_REFUSED in a browser
Use: prod-gate.sh --mark-blocked <host> "<reason>". If the gate exits 4, the host is blocked:
report that check UNMEASURED with the gate's reason, and never retry. If it exits 5,
another agent held the host. Nothing was sent, so call again, at most twice more; after a
third 5, report the check UNMEASURED: production gate busy. The local site is not gated.
The browser suite (Step 6.5) goes through the same gate but is never run beside the agents: it
starts only after all of them have returned, because it holds the host lock for many minutes.

Read ${CLAUDE_PLUGIN_ROOT}/agents/<agent>.md before you start. When it differs from the definition
you were loaded with, the file on disk wins (a plugin updated since the session started keeps its
old agents loaded until /reload-plugins); say in `notes` that it differed.

Run every id on your Must-run list and report each one. Return the findings in the Report contract of skills/wp-audit-standards/SKILL.md, with exactly its key names (`check`, `ownership`, `auto_fixable`, ...), a `checks_executed` array of every id you ran (passes included), each id in one place only (a failing check is not also a pass). Write your full report to `<out>/agents/<agent>.md` (create `agents/` if missing); write auxiliary files (measurements, screenshots, helper JSON) under `<out>/agents/measurements/`, not in `agents/` itself and return to the parent only the findings JSON plus a summary of fewer than 15 lines. Write the file for each finding in this format:

[<SEVERITY>] <CODE>: <message> (<file>:<line> if applicable)
  Resource: <the stable thing this is about — see the resource table in Step 7>
  Fix: <auto|manual>
  Owner: <code|setting|content|manual>
  Design impact: <true|false>
  Root cause: <optional short slug shared by every finding that one defect causes, e.g. display-errors>
  Method: <description of fix>

Where SEVERITY is one of: CRITICAL, WARNING, INFO
Where Owner says where the fix LANDS, never whether you can apply it:
  code     — a file in the theme. Travels with the commit.
  setting  — a WordPress option, a plugin's configuration, a server rule. Applied with
             WP-CLI here and NOT carried by the commit, so it is a step to repeat on
             staging and production.
  content  — a text somebody has to write or decide.
  manual   — human judgement or an external tool.
A fix you apply automatically is still `setting` if it wrote to the database.
Where Design impact is `true` when applying the fix could change how the site renders: a colour,
  a font, a size, spacing, an asset's dimensions, a new or changed CSS rule, or a tag or class
  change (a `<span>` that becomes a `<button>` changes the render with no value edited). It is
  independent of Owner, and `false` means the fix leaves every computed style and box as it was.
  `/wp-audit` Step 9 never applies a `true` finding without asking.
Where CODE follows the pattern: SEC-NNN, SEO-NNN, A11Y-NNN, PERF-NNN, WP-NNN, GEO-Dnn/Axx/Uxx/Pxx, UX-NNN, STORE-NNN

The findings JSON you return has exactly this skeleton. Keep every top-level key, even when
its list is empty; `findings` holds FAIL rows only, one object per defect and resource:
{
  "category": "<category>",
  "checks_executed": ["<every id you ran, passes included>"],
  "paths_covered": ["<theme or plugin directory you read, from the site root>"],
  "findings": [
    { "check": "<CODE>", "status": "FAIL", "severity": "<CRITICAL|WARNING|INFO>",
      "ownership": "<code|setting|content|manual>", "resource": "<resource>",
      "message": "<one sentence>", "evidence": "<command, selector or value>",
      "fix": "<how to fix it>", "auto_fixable": false, "design_impact": false,
      "root_cause": "<slug or null>", "file": "<path or null>", "line": null }
  ],
  "measurements": [ { "check": "<a counted CODE>", "population": "<the set counted>", "total": 0, "measured": 0, "failing": 0, "missed": [] } ],
  "unmeasured": [ { "check": "<CODE>", "reason": "<what stopped it>" } ],
  "not_applicable": [ { "check": "<CODE>", "reason": "<why it does not apply>" } ],
  "scope_notes": ["<a limit of a result that the reader of the report has to know, in the report's language>"],
  "vendor_notes": ["<what read-only code held, one line per plugin or theme>"],
  "notes": ["<a note for whoever runs the audit: how the scan went, what to check by hand>"]
}
`paths_covered` lists the theme and plugin directories (or files) you really read for every source
check in `checks_executed`, as `wp-content/plugins/<slug>`. Leave out one you only sampled or never
opened: an old finding there stays open, where listing it would close a defect nobody looked at. Drop
the key only when your category reads no source.
Write the `resource` of a code file from the site root too: `wp-content/themes/<slug>/inc/x.php:12`,
never `inc/x.php:12`. The short form does not say which theme or plugin it is in, and the ledger
then has to leave the entry open or guess.
`measurements` holds one row per counted check you ran ("Counted checks" in
skills/wp-audit-standards/SKILL.md) and is `[]` when your category has none. `total`, `measured` and
`failing` are whole numbers, with failing <= measured <= total; a row in any other shape is refused.
A note about the scan is never a row in `findings`: it has no catalog id and no defect. The report
prints `scope_notes` and `vendor_notes` in its scope section, and never `notes`: those are for the
operator. A result that holds only under a condition (measured on the copy, to confirm in production,
a part that could not be read) goes in `scope_notes`.
```

Use these `subagent_type` values:
- `wp-audit-security` — security checks (file permissions, SQL injection, XSS, nonces, ABSPATH, wp-config hardening, AIOS configuration)
- `wp-audit-seo` — SEO checks (meta tags, schema markup, sitemap, robots.txt, Rank Math configuration, heading hierarchy, canonical URLs)
- `wp-audit-a11y` — accessibility checks (skip links, ARIA attributes, alt text, color contrast references, focus styles, semantic HTML, keyboard navigation)
- `wp-audit-performance` — performance checks (asset enqueuing, image optimization, caching headers, database queries, lazy loading, render-blocking resources)
- `wp-audit-practices` — best practices checks (ABSPATH guards, escaping, i18n, theme supports, coding standards, enqueue patterns, template hierarchy)
- `wp-audit-geo` — GEO/AI-agent readiness checks (ORA layers Discovery/Access/Usability/Payments, AI crawler allowlist, `llms.txt` and ARD catalog, rendered-head DOM checks, agent-skills index, is-agentic live scan)
- `wp-audit-ux` — usability checks (forms and data entry, navigation and task flow, links followed rather than inferred, hover and active states, rendered line length per breakpoint, logo and typography consistency across pages)
- `wp-audit-store` — store checks, only when `site.commerce` is `woocommerce` (setup drift, store pages, shop and cart from outside, policy pages, email sender, shipping, tax, product data, failed scheduled actions, order-table sync, launch state). Its prompt also carries the WordPress root and `Report-only`: the agent passes `--read-only` to its tool on a report-only run

**Shard by surface when the read-only scope is large.** One agent per category cannot read a
parent theme plus two dozen plugins, and an agent that cannot narrows on its own and says so
only in a closing line. On an adopted site (Step 2.2), count `code_scope.read_only`: when it
holds more than 6 paths, or any path over ~5 MB of PHP/JS, dispatch each source-reading
category once per group instead of once per category:

| Group | Contents |
|---|---|
| editable | every `code_scope.editable` path |
| parent theme | the read-only theme path |
| large plugins | read-only plugins over ~5 MB (page builders, commerce, form suites) |
| mid-size plugins | ~500 KB to 5 MB, batched about 6 per agent |
| small plugins | under ~500 KB, batched about 12 per agent |

Every shard prompt names its own paths and says "your surface is exactly these paths; the
checks that are not about source files (rendered output, options, headers) run in the
`editable` shard only". SEC-051 runs in the read-only shards, each over its own paths, and not in
`editable`. Each shard returns its own `checks_executed` and its own `paths_covered`:
a check that ran in one shard closes old findings only in the files that shard read, and a shard
file with no `paths_covered` closes none. Step 7 merges shards per
category: findings concatenate, `checks_executed` is the union, and Step 6.8's coverage is
computed on the union, so a check that no shard executed is reported as never run. Keep the
dispatch to at most 4 agents at a time. The rendered-surface categories (`seo`, `geo`,
`a11y` page checks, `usability`, `store`) are not sharded: their surface is the site, not a path list.

**`wp-audit-ux` is dispatched with the page list from Step 2.7, and its prompt says so.**
It is the only auditor whose scope is a set of URLs rather than the theme directory, and an
agent given no pages audits nothing while reporting cleanly.

**Error handling:** If an agent fails:
1. Note which agent failed and the error message
2. Continue with remaining agents (do not block the entire audit)
3. Mark the failed category in the report
4. Skip the failed category in the fix phase

## Reports on disk and the run state

The parent never keeps an agent's full report in its context. The agent's full report goes to `<out>/agents/<agent>.md`, for example `<out>/agents/wp-audit-security.md`, and what comes back to the parent is the findings JSON and a summary of fewer than 15 lines. The parent writes the file itself from the returned text when the agent could not (an agent without write access), **as soon as that agent returns and before the Step 7 synthesis**. The returned findings JSON is also saved as `<out>/agents/<agent>.json` (a shard as `<agent>-<shard>.json`), because Step 6.8's `bin/audit-coverage.mjs --results <out>/agents` and Step 8.5's `bin/audit-report.mjs --agents <out>/agents` read that file, and nothing else: both tools read only `wp-audit-*.json` in that directory and skip every other `.json` (they name the skipped files on stderr). Anything else an agent produces, such as a target list for another agent, screenshot folders, raw measurement dumps or a second copy of a report, goes in `<out>/agents/measurements/`, never beside the result files. Synthesis reads the findings back from `agents/`, not from memory, so a `/clear` between Step 6 and Step 7 loses nothing.

A returned JSON with a top-level `"blocked"` key (the agent could not read `.claude/CLAUDE.md` or another input) counts as 0 executed checks, so Step 6.8 point 4 sends its category's missing ids back once through `--list`, with the blocked reason quoted in that re-dispatch. A blocked reason is not an allowed blocker: if the agent comes back blocked again, `--final` still exits `1` and the report says `INCOMPLETE`, and the parent writes the agent and its `blocked` reason into the Step 6.8 point 5 summary, so the gap has a stated cause.

`<out>/run-state.json` is what makes the run resumable. Create it before dispatch and rewrite it after every step that finishes:

```json
{
  "host": "https://example.test",
  "tier": 2,
  "flags": ["--all", "--report"],
  "categories": ["security", "seo"],
  "steps_done": ["2", "3", "6"],
  "agents_done": ["wp-audit-security"],
  "next": "Step 6: dispatch wp-audit-seo"
}
```

On start, if `<out>/run-state.json` exists, offer to resume from `next` instead of starting over: reuse its flags, host and tier, and skip every agent listed in `agents_done` whose `agents/<agent>.md` exists. A run whose state file is missing or unreadable starts fresh.

When Step 8 (and 8.5) finish and the fix offer is next, `/wp-audit` writes `next` as "Step 9: offer fixes" and suggests `/clear` before it: the synthesis is on disk, and Step 9 reads it from there.
