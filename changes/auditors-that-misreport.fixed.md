- **Auditors no longer give a verdict on something they did not measure.** Security: three AIOS keys
  that the plugin does not have are replaced by the real ones; SQL injection is looked for in every
  `$wpdb` read, not only `query()`; empty guard files in `uploads` are not backdoors
  (`php-in-uploads.php` reads what would run); `WP_DEBUG_DISPLAY` counts only with `WP_DEBUG` on.
  Performance: a site with no object cache passed; OPcache, memory and page time were WP-CLI's own.
  Accessibility and practices: a child or block theme with no `header.php` of its own was a false
  CRITICAL. GEO: the site type probe was fatal without ACF, and a `noindex` page was asked for a
  canonical. SEO: robots are read as they apply, type defaults included; sitemap checks cover every
  public type; no meta description at all read as OK; child themes are scanned. Changed checks carry
  a new revision (`@2`), so a project audited before is told to measure them again.
