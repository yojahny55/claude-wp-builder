# Content and link procedures

Moved out of `agents/wp-audit-seo.md`, which keeps the check tables and says when to read this file.

## Contents

- [Procedure — content and link checks](#procedure--content-and-link-checks)

### Procedure — content and link checks

Any step here that requests many URLs — following links, rendering heads — follows
*Link and page sweeps against a site* in `skills/wp-audit-standards/SKILL.md`: at most 4
requests in flight, WP-CLI or the database before HTTP, term archives sampled, and
`bin/link-sweep.mjs` instead of a hand-written crawler.

1. **SEO-035 to SEO-037** — 60 characters is the safe Latin-script limit: Google truncates by
   pixel width (~580px), so CJK and Cyrillic titles hit it sooner.
2. **SEO-039** — only a finding when Rank Math is active. Rank Math is the single schema source;
   a theme that also emits JSON-LD produces two blocks and Google may trust neither.
   The theme grep misses one duplicate that no theme file prints: **WooCommerce's own
   BreadcrumbList.** `WC_Structured_Data` hooks `generate_breadcrumblist_data` to
   `woocommerce_breadcrumb`, so every page that calls `woocommerce_breadcrumb()` (shop, product
   categories, single product, often a 404 override) gets a WooCommerce BreadcrumbList next to
   Rank Math's. Count `"BreadcrumbList"` in the rendered HTML of the shop page and one product
   category; more than one is SEO-039, with the resource set to that page. Adding
   `woocommerce_breadcrumb()` to a template to fix a missing-breadcrumb finding creates this
   duplicate on the spot, so re-count after that fix. The fix keeps the visible trail and
   removes only WooCommerce's schema, when Rank Math is active:

   ```php
   add_action( 'init', function () {
   	if ( function_exists( 'WC' ) && WC()->structured_data && defined( 'RANK_MATH_VERSION' ) ) {
   		remove_action( 'woocommerce_breadcrumb', array( WC()->structured_data, 'generate_breadcrumblist_data' ), 10 );
   	}
   }, 20 );
   ```
3. **SEO-044** — flag affiliate `href`s without `rel="sponsored"`, and any `target="_blank"`
   without `rel="noopener"`.
4. **SEO-045 / SEO-046** — skip unless Polylang is active with more than one language. Not every
   post needs a translation, but every post needs a language assigned.
5. **SEO-048** — `wp_strip_all_tags()`, then count with the Unicode pattern in
   the check table. `str_word_count()` is ASCII: it splits `categoría` in two, so a thin page in
   Spanish or French passes. The pattern needs spaces between words: for Chinese, Japanese or Thai
   report `N/A` ("the language has no spaces between words"). Under 300 words is thin unless
   the page is deliberately navigational (contact, thank-you, legal stub) — say which it is.
6. **SEO-049** — resolve each `data-src` / `poster` path against `get_template_directory()` and
   report the missing file, not just the attribute.
7. **SEO-050** — a physical `llms.txt` goes stale the moment content changes; it should be a
   rewrite endpoint generated from Rank Math's schema data.
8. **SEO-023** — when a description is absent Google writes the snippet itself, and on a
   non-English page it will often write it in English, which costs the click before the visitor
   ever sees the site. The finding names each URL; a count alone (`18/24 pages have meta
   descriptions`) leaves the reader to re-derive which six.
9. **SEO-053** — cannibalization is two of the site's own URLs competing for one intent, and
   the usual pair is a thin term archive against the real article:

   ```bash
   $WP eval "
   foreach (get_terms(array('taxonomy' => 'category', 'hide_empty' => true)) as \$t) {
       \$hits = get_posts(array('post_type' => array('post','page'), 'post_status' => 'publish',
                                 's' => \$t->name, 'posts_per_page' => 5, 'fields' => 'ids'));
       if (\$hits) { echo \$t->slug . ' archive vs: ' . implode(',', \$hits) . PHP_EOL; }
   }
   "
   ```

   Report a pair when a term archive and a post share the intent **and** the archive is the
   weaker page — thin body copy, no meta description, absent from the sitemap. The fix is a
   decision, not an edit: noindex the archive, or make it the canonical hub and point the post
   at it. Recommend one and say why; never silently noindex an archive that earns traffic.

10. **SEO-054** — a menu item that goes nowhere is a dead end for a crawler and for a visitor,
    and it is invisible in the theme: a `custom` item stores its target in
    `postmeta._menu_item_url`, so nothing in `header.php` or `footer.php` shows it. Menus
    assigned through a nav-menu **widget** are easy to miss for the same reason — look in
    `$WP widget list <sidebar>` as well as at the theme's registered locations.

    ```bash
    $WP eval-file ${CLAUDE_PLUGIN_ROOT}/skills/wp-cli-patterns/scripts/audit-menu-links.php
    ```

    Three shapes, and the fix differs:

    | Stored `_menu_item_url` | Fix |
    |---|---|
    | `#` or empty, on an item with **no children** | repoint at the page it was meant to open, as a `post_type` item |
    | an absolute URL on the development host | convert to a `post_type` item so the URL derives from `siteurl` at runtime |
    | `#` on an item that **has children** | not a finding — see below |

    **Items with children are excluded, and the exclusion is not optional.** A `custom` item
    with `#` that has children is a submenu header: it is not supposed to navigate, and the
    theme opens its submenu on hover or tap. Without the exclusion this check fires on almost
    every menu that has a submenu at all, and the real broken links are lost in the noise.

    Prefer converting to a `post_type` item over editing the URL. A `post_type` item derives
    its URL from `siteurl` at render time, so it survives a migration to another host; a
    `custom` item carries whatever host was typed into it, which is how SEC-036 findings get
    created in the first place.
