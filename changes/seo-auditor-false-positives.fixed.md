- **The SEO auditor no longer reports defects the site does not have.** A read-only run on a
  bilingual store showed several. SEO-032 read three Rank Math options that do not exist, and the
  Rank Math configurator wrote the same three, so its fix changed nothing; both now use the options
  Rank Math reads. SEO-027 and SEO-028 look at the served `robots.txt` and `llms.txt`, not for a
  file. SEO-038 skips noindexed pages, SEO-040 no longer calls the front page or an archive a broken
  `hreflang` target, and SEO-041 ignores pages that redirect. SEO-048 counts accented words once,
  SEO-052 accepts the front-page title the plugin itself recommends, SEO-012 counts the SEO plugin's
  JSON-LD, and SEO-074 also looks for `wc_get_product_terms`. The four live checks now have an id.
