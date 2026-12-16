- **The audit's probes drop the last rows that were not defects.** On a real build 192 of the 204
  `UX-018` rows of `bin/ux-probe.mjs` were buttons, icons and card titles; only a link that reads
  as running text is listed now. A required field that is the only one of its form carries
  `only_field: true`: there is nothing optional to tell it apart from. `bin/target-hit-test.mjs`
  measures a page named in both `--pages` and `--not-found` once, not twice, and
  `bin/theme-template-check.mjs` no longer prints a NUL byte for a class with two PHP parts, which
  made `grep` treat the whole report as binary.
