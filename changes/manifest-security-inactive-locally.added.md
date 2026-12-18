- **A security plugin kept off locally and active in production is recorded.** An adopted
  manifest could not say it: `keep-inactive` left the plugin out of `stack`, so
  `stack.security` stayed `none` and `/wp-audit` offered to install a second one. A known stack
  plugin kept inactive now sets its `stack.<concern>` (when nothing else owns it) and lists the
  concern in the new `stack_inactive_locally`; `refresh` and `adopt --replace` recompute it, and
  the generated block shows `security=aios (inactive locally)`. The AIOS agent installs and
  configures nothing then, and the security auditor marks its AIOS option checks `N/A (config
  only: plugin inactive locally, measure on production)` instead of absent.
