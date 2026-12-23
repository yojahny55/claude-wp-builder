- **`--summary` counts a page with two names once, as the report does.** An older ledger can hold one
  page as `page:shop/x/` and as `page:/shop/x/`. With one of them accepted and the other open, the
  report set the defect aside, while `--summary` and `/wp-status` still counted it as open.
  `--summary` now counts defects, with the number of entries in the file as `entries` in its JSON, and
  `--reconcile` writes the decision on the open entry too, with a line that says so. `--unaccept`
  gives both back.
