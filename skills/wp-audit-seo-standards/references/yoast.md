# Yoast SEO — option and meta map for the `/wp-audit` SEO checks

Read when `stack.seo` is `yoast`. The check codes are the same as for Rank Math
(`agents/wp-audit-seo.md`, Step 2); this file says where Yoast stores what each one looks at.
Every key below was confirmed on a live Yoast 29.1 install and in the plugin source. Reads use
`$WP option get <name> --format=json` or a read-only `$WP eval`; do not invent keys or WP-CLI
subcommands. Yoast free keeps no address, no 404 log and no redirects.

Three options hold the settings: `wpseo` (features), `wpseo_titles` (titles, archives,
breadcrumbs, knowledge graph) and `wpseo_social` (Open Graph, social profiles).

## Check by check

| Code | Where Yoast keeps it | Passes when |
|---|---|---|
| SEO-020 | `$WP plugin is-active wordpress-seo` | exit 0 |
| SEO-021 | `wpseo`: `enable_xml_sitemap` (a setting), `indexables_indexing_completed` (a state Yoast stores, read-only: never written, reported `manual` when false); informational `keyword_analysis_active`, `content_analysis_active` | both are true. Indexables not built means stale schema, breadcrumbs and sitemap |
| SEO-024 | postmeta `_yoast_wpseo_focuskw` on published pages | non-empty (INFO) |
| SEO-025 | `wpseo_titles`: `company_or_person` (`company` or `person`), `company_name` with `company_logo` or `company_logo_id`, or `company_or_person_user_id` for a person; `website_name`; `org-email`, `org-phone` (contactPoint) where present. `wpseo_social`: `other_social_urls`, `facebook_site`, `twitter_site` (sameAs) | identity and logo set. An empty `company_logo` is a finding; empty sameAs is INFO |
| SEO-026 | `wpseo.enable_xml_sitemap`, and `GET /sitemap_index.xml` | true, and 200 with an XML content type |
| SEO-029 | `wpseo.enable_index_now`; `index_now_key` fills on first use | true. Key absent means a version without IndexNow: `N/A` |
| SEO-030 | `wpseo_social`: `opengraph`, `og_default_image`, `og_default_image_id` | `opengraph` true and an image set |
| SEO-032 | `wpseo_titles`: `noindex-tax-post_tag`; `disable-date` or `noindex-archive-wpseo`; `disable-author` or `noindex-author-wpseo` | each archive is disabled or noindexed |
| SEO-033 | `wpseo_titles.breadcrumbs-enable`; the theme calls `yoast_breadcrumb()` (SEO-010 greps for it) | true |
| SEO-034 | `wpseo_titles.stripcategorybase` | true when the site uses category archives |
| SEO-052 | `wpseo_titles`: `website_name`, `company_name`, `alternate_website_name` | the first two agree with `get_bloginfo('name')` and the served `og:site_name` / schema `WebSite.name`; `alternate_website_name` is empty or a different name, never the same one |
| SEO-057 | `wpseo_titles`: `company_name`, `org-phone`, `org-email` | name, phone and email agree with the rendered JSON-LD and the footer. Yoast free stores no address, so its absence there is not by itself a finding; compare the address between the rendered HTML and the options page |

## Where to look when a served value is wrong

The head sweep (SEO-023, SEO-035, SEO-036) measures the served output. When it is wrong:

- Templates in `wpseo_titles`: `title-<post_type>`, `metadesc-<post_type>`, `title-home-wpseo`,
  `metadesc-home-wpseo`, `title-tax-<taxonomy>`, `metadesc-tax-<taxonomy>`,
  `title-archive-wpseo`, `title-author-wpseo`. They use `%%variables%%` such as `%%title%%`,
  `%%sitename%%`, `%%sep%%`.
- Per post: `_yoast_wpseo_title`, `_yoast_wpseo_metadesc`, `_yoast_wpseo_canonical`,
  `_yoast_wpseo_meta-robots-noindex` (`1` is noindex, `2` is index). A per-post value beats the
  template; an empty one falls back to it.
- Yoast keeps a copy of each value in its `yoast_indexable` table and refreshes it when the post
  meta changes (an `updated_post_meta` watcher), so a meta written by WP-CLI is picked up.

## Tables (PERF-060)

`{prefix}yoast_indexable`, `yoast_indexable_hierarchy`, `yoast_migrations`, `yoast_primary_term`,
`yoast_seo_links`, with `$wpdb->prefix`. `yoast_expiring_store` also exists but is a cache and is
not checked. PERF-073 is `N/A (Yoast keeps no 404 log)`.

## Not covered

Yoast Premium features (redirects manager, extra schema controls) and the Local SEO add-on are
out of scope: a check never reports their absence.
