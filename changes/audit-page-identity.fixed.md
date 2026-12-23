- **One page no longer has two names in the audit's ledger.** The browser suite filed a finding
  under the page's label (`page:home`, `page:shop/x/`) and the agents under its path (`page:/`,
  `page:/shop/x/`), so `--reconcile` could close a defect under one name and open it as new under
  the other. A site-level criterion was filed as `page:8 paginas`, an id that changed as soon as
  one page was fixed. The suite now writes the path, or `site`. The names `/wp-audit` gave the pages
  in older ledgers and reports still match, and `--accept`, `--unaccept` and `--mark-fixed` take
  either spelling. A page label written by hand in `audit.config.js` comes back once as new.
