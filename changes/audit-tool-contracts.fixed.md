- **The audit's tools and instructions stop misreading a healthy site.** `bin/clone-preflight.sh`
  called a page behind a login (`302` inside the site) a rewrite failure and blocked every page
  check; a redirect on the audited host now counts as an answer, and a site that only redirects
  gets its own diagnosis. `bin/theme-template-check.mjs` reported regular expressions and the
  theme's `tests/` as missing Tailwind utilities. The dispatch JSON skeleton had no
  `measurements`, so agents guessed its shape and the coverage gate refused the report; it also
  tells an agent loaded before a plugin update to follow the file on disk. SEC-005 and SEC-010
  matched empty defaults and SVG path data, WP-048 ran without the theme path it classifies by,
  GEO-A11 assumed English slugs, and GEO-A04 gave no verdict for a cut slug that redirects to its
  own post (now INFO under its own resource).
