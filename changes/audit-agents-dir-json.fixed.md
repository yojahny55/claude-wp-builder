- **Agents directory read only for result files.** `bin/audit-coverage.mjs` and
  `bin/audit-report.mjs --agents` read every `*.json` in the agents directory, so an
  auxiliary file an agent left there (a target list, a duplicate report) failed the run with
  "no recognisable category". They now read only `wp-audit-*.json`, name the skipped files on
  stderr, and the dispatch contract sends measurements and other artefacts to
  `agents/measurements/`.
