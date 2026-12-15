- **hreflang `x-default` on every page of a Polylang theme.** Polylang prints `x-default` only on
  the front page and only when the default language has a URL prefix, so inner pages named their
  translations and no fallback. Both Polylang `inc/i18n.php` variants now filter
  `pll_rel_hreflang_attributes` and add `x-default` as the default language's URL when it is not
  already set; `wp-polylang` documents the filter for sites not built from the starter, and
  SEO-041 reports a page with alternates and no `x-default` as INFO.
