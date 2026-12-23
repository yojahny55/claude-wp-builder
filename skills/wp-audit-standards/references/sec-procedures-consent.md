# Security procedure — trackers, storage and consent before the choice (SEC-047, SEC-048, SEC-049)

Part of the `wp-audit-standards` skill. Read before SEC-047, SEC-048 or SEC-049. The agent's Tier 2 table holds the rows; this file holds the probe command, where to run it, how to read its report and the fix text.

## Contents

- Run the probe
- Where to run it
- Reading the report
- Fix text

### Procedure — SEC-047 to SEC-049 (what a page does before the visitor chooses)

A site can show a consent notice and still load its analytics and pixels on the first request,
under the notice. The source does not settle it: the tag may come from a plugin option, a tag
manager or a page builder, and the consent plugin may or may not hold it back. One tool measures
the three checks on a real first visit.

**Run the probe.** One run answers the three ids. Pass the page list of the dispatch, at most 10
pages, one per template (home, a post, contact, and on a store a product):

```bash
node ${CLAUDE_PLUGIN_ROOT}/bin/consent-probe.mjs --site "<site-url>" --pages "/,/contact/" \
  --out <out>/agents/measurements/consent-probe.json
```

- It never presses accept or reject, and neither do you, with any tool: some plugins store the
  answer on the server. What happens after a choice is out of these checks.
- Tracker requests are recorded and stopped, so the audit leaves no visit in the client's
  analytics. The cookies those trackers would have set are never written, and SEC-048 comes back
  `UNMEASURED` for that reason. `--allow-trackers` lets them load and measures it: pass it
  only when the user agreed to a real visit in their analytics, never on your own.
- `--own-hosts` names the site's own asset hosts on another domain (a CDN), so they are not
  reported as third parties. `--tracker-hosts` adds a tracker the list does not know.
- Exit `0` no finding, `1` findings, `2` could not measure, `6` a public host outside the gate,
  `64` usage, `3` crash. Exit `0` is not a pass by itself: a check can still be `UNMEASURED`.

**Where to run it.** On a local clone, run it on the clone: these three checks are clone-safe.
The exception is a clone whose analytics or consent plugin is on the `Clone-suppressed plugins`
line. There the clone does not do what production does, so measure the confirmed public URL, or
report the three ids `UNMEASURED` ("needs the public URL"). A public host goes through the gate,
and the tool refuses to run outside it:

```bash
WP_AUDIT_GATE_DIR=<gate dir> ${CLAUDE_PLUGIN_ROOT}/bin/prod-gate.sh <prod-host> -- \
  node ${CLAUDE_PLUGIN_ROOT}/bin/consent-probe.mjs --site "https://<prod-host>" --pages "/,/contact/" --out <file>
```

When the gate exits `4`, the three ids are `UNMEASURED` and nothing is retried. When a page of the
report says `host blocked`, mark the host blocked as the agent's Rules say.

**Reading the report.** `checks` holds one verdict per id: copy its `status`, `severity`,
`message` or `reason`, and use the host, vendor, `sample` and page as the evidence. Do not
upgrade an `UNMEASURED` to a pass, and do not turn a clean run into one when the tool did not run.

| Id | WARNING | INFO | UNMEASURED | PASS or N/A |
|---|---|---|---|---|
| SEC-047, requests | a known tracker was requested | only embedded services (fonts, maps, video, captcha, cookieless analytics) or hosts no list knows | a page did not answer | no third party contacted |
| SEC-048, storage | a known non-essential name was written | only names no list knows | trackers were stopped, so their cookies never existed | essential names only, or none |
| SEC-049, notice | no notice, or a notice with no way to refuse | the first layer offers settings and no refuse button | a consent platform is loaded and showed nothing (it may hide by country), or a stopped tag manager could load one | a refuse button is there; `N/A` when there is no tracker |

- An unknown host or name is reported as unknown. Say `confirm what it is for`, never `tracker`.
- `phase: "interaction"` marks what loaded after the first mouse move and wheel turn, which the
  probe makes because many sites hold scripts until then. It still happened before any choice.
  The wheel is not turned while a notice is on screen, because some notices take scrolling for an
  acceptance: that page has `scrolled: false`, and a pass there does not cover scripts held until
  the first scroll. Say so in `scope_notes`.
- SEC-049 is judged page by page: a notice on the home page does not cover a landing page that
  loads a tracker without one, and the finding names that page.
- `consentMode` lists the Google Consent Mode defaults the page set. With `denied` the tag still
  makes its request, so the finding stands; quote the defaults beside it.
- `declared` lists trackers in the markup that were not requested: held back, which is the
  behaviour wanted.
- The resource is the tracker's vendor for SEC-047, the cookie or key name for SEC-048 and
  `consent-notice` for SEC-049, one finding per id.

**A finding is a measurement, not a legal opinion.** The report says what loaded, what was
written and which buttons were shown, before any choice. It never says that the site complies or
fails to comply with the GDPR or any other law. Which rules apply depends on the visitors and the
purposes, and the client's adviser decides that.

**Fix text.** `Fix: manual`, always, and `Design impact: true` when the fix adds or changes a
notice. `Owner: setting` for a plugin or tag-manager option, `code` for a tag the theme prints,
`manual` when nobody has chosen a consent tool yet.

- A consent plugin is active and the tracker loads anyway: connect the two in the plugin's own
  settings (its service or integration list, or its script-blocking option). On an adopted site
  never recommend a second consent plugin.
- No consent plugin: say that one is needed if the trackers stay, and let the user choose it. The
  store profiles of this plugin name `complianz-gdpr`; that is an example, not a requirement.
- The theme prints the tag: load it from the consent plugin's hook, or print it with the
  attributes the plugin releases on consent, in `code_scope.editable` only.
- The tracker is not used any more: removing it is the shortest fix. Ask, never remove it.
- `sbjs_*` cookies come from WooCommerce's order attribution. The switch is WooCommerce >
  Settings > Advanced > Features, and turning it off loses the origin of new orders.
- Fonts from a third party: hosting them on the site removes the request (`/wp-init` does it).
