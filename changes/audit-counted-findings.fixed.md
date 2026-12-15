- **A finding about many pages is no longer closed by re-reading a few.** Counted checks
  (SEO-023, SEO-031, SEO-035 to SEO-037, SEO-070 to SEO-072) carry a `measurements` row with
  the set counted, and `bin/audit-report.mjs` reports a previous finding as resolved only when
  the new row covers that same set in full. One listed as executed with no count becomes
  `UNMEASURED`. Before, a check of 8 URLs closed a finding about 106, and an image check
  reported with no number closed one about 109. A partial fix now closes the URLs it fixed and
  leaves the rest open.
