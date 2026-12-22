- **CI runs the browser half of eight more checks, and the WordPress checks in parallel.** Those
  eight had no browser in CI, so their browser half was skipped on every pull request. They now run in the
  `Browser devices` job, where a missing browser fails them. The WordPress fixture checks run in
  three groups with a database each instead of one ten-minute series.
