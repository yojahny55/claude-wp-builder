# Commerce procedure

Moved out of `agents/wp-audit-seo.md`, which keeps the check tables and says when to read this file.

## Contents

- [Procedure — commerce checks (SEO-064 to SEO-068)](#procedure--commerce-checks-seo-064-to-seo-068)

### Procedure — commerce checks (SEO-064 to SEO-068)

Read `skills/wp-audit-seo-standards/references/woocommerce-seo.md` (§18) before running these; it
carries the curl snippets and the rationale for each. Do not run this section at all when the site is not a
store — see step 1 below.

1. **Applicability gate first.** Read `site.commerce` from `/wp-audit` Step 2.3. `none` means
   report all five as `N/A ("no WooCommerce")` and exclude them from the denominator. Never
   re-detect WooCommerce with your own plugin check — Step 2.3 already did it once for the
   whole audit.
2. **Production host, never the clone**, for every check that fetches a page (SEO-064,
   SEO-065, SEO-066) and for the sitemap-file fetches and any capped fallback sample in
   SEO-067. Per Step 2.3: when `local_clone` is true, use `--host` if given, otherwise ask the
   user for the production URL (default `wordpress.url_origin`) and fire no request until it is
   confirmed. With no public URL, the check is `UNMEASURED`, never `PASS` — a local Apache
   honors a `.htaccess` canonical rule a production Nginx would ignore, which would turn a real
   defect into a false pass. Every fetch in §18 follows redirects with a bounded `-L` (`
   --max-redirs 3 --max-time 15`); no output from a fetch (empty body, timeout, redirect past
   the cap) is `UNMEASURED` for that check, never read as a match or a pass.
3. **Sample one category and one product**, the same way the rendered-head snapshot samples
   posts — fetch each page once and reuse the parsed DOM for every check that reads it, rather
   than re-fetching per code.
4. **SEO-064** — build the filtered URL from a real filter/sort link your fetch of the category
   page already contains (a genuine `orderby=price` or `filter_` href), not a guessed
   parameter.
5. **SEO-065** — needs a category with 2+ pages of products; if none exists in the catalog,
   report `UNMEASURED` ("no paginated category in this catalog"), not `N/A` — the check applies
   to the store, the sample just doesn't exist yet.
6. **SEO-066** — the "real stock" side is the page's own rendered class, never a WP-CLI stock
   query against the local database: the clone's DB can be stale relative to production, and
   comparing a live claim against a stale value manufactures a false finding either way.
7. **SEO-067** — fetch only the sitemap FILES (index plus each `product-` and
   `product_cat-sitemap*.xml` entry, capped at 50 files), never every URL they list. Compare
   each listed URL's noindex signal via WP-CLI (`rank_math_robots`/Yoast postmeta for a post,
   term meta/`wpseo_taxonomy_meta` for a `product_cat` term) — this is the primary method, not
   a fallback, because a live fetch per URL turns a catalog-sized sitemap into a catalog-sized
   number of production requests. Only the URLs that resolve to neither a post nor a term fall
   back to a live fetch, capped at 50 of them.
8. **SEO-068** never fetches anything. Fire it once, from the migration signals already read in
   `/wp-audit` Step 2.3 / `.wp-create.json`, not once per URL.
