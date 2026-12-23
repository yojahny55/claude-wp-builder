- **`/wp-audit` measures what a page does before the visitor answers the cookie notice.** No
  check looked: a site whose analytics and advertising pixels loaded on the first request, under
  its own notice, passed every category. Three checks in the security audit cover it: SEC-047
  (requests to trackers), SEC-048 (non-essential cookies and storage) and SEC-049 (trackers with
  no notice, or a notice that cannot be refused). `bin/consent-probe.mjs` measures them on a first
  visit per page. It records tracker requests and stops them, so an audit adds no visit to the
  client's analytics, presses neither accept nor reject, and refuses a public host outside
  `bin/prod-gate.sh`. A third party that no list knows is reported as unknown, not as a tracker,
  and the report states what was measured, never whether the site meets a law.
