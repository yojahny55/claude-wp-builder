# Rendered-head procedure

Moved out of `agents/wp-audit-seo.md`, which keeps the check tables and says when to read this file.

## Contents

- [Procedure — rendered-head checks (SEO-038, SEO-040 to SEO-043, SEO-051, SEO-052)](#procedure--rendered-head-checks-seo-038-seo-040-to-seo-043-seo-051-seo-052)

### Procedure — rendered-head checks (SEO-038, SEO-040 to SEO-043, SEO-051, SEO-052)

SEO-038, SEO-040 through SEO-043, SEO-051 and SEO-052 all compare a value in the rendered
`<head>` against what WordPress says the post should be. Render every published permalink
**once** and reuse the snapshot for all of them — do not fetch the site once per code.

Parse the head with `DOMDocument`, not a regex. Attribute order is not fixed (`<link href=…
rel=canonical>` is as valid as the reverse), attributes may be single-quoted, and a regex
that assumes otherwise returns an empty string — which reads as "no finding" and passes a
site that is actually broken.

The sample is posts and pages, plus every other post type with a public page of its own: products
and the types `/wp-cpt` registers. Each has its own cap: in one query ordered by date, a large
catalogue would push the pages out of it. A type with no single page, or one left out of search
as page-builder templates are, is not sampled.

This costs one HTTP request per post, issued by the site against itself, so it is capped at
50 posts and pages and 10 of each other type by default — enough to characterise a template set,
and short of the point where a large site starts timing out under its own audit. Raise `\$limit`
or `\$type_limit` when the finding needs to name every affected post rather than prove the defect
exists, and say in the report how many of each `type` were sampled out of how many published.

```bash
$WP eval "
\$limit = 50;
\$type_limit = 10;
\$out = array();
\$front = (int) get_option('page_on_front');
\$fronts = \$front && function_exists('pll_get_post_translations') ? array_map('intval', array_values(pll_get_post_translations(\$front))) : array();
\$fronts[] = \$front;
\$prev = libxml_use_internal_errors(true);
\$sample = get_posts(array('post_type' => array('post','page'), 'posts_per_page' => \$limit, 'post_status' => 'publish'));
foreach (array_diff(array_filter(get_post_types(array('exclude_from_search' => false)), 'is_post_type_viewable'), array('post', 'page', 'attachment')) as \$type) { \$sample = array_merge(\$sample, get_posts(array('post_type' => \$type, 'posts_per_page' => \$type_limit, 'post_status' => 'publish'))); }
foreach (\$sample as \$p) {
    \$url  = get_permalink(\$p->ID);
    // No redirects: a followed one stores another page's head under this URL.
    \$res  = wp_remote_get(\$url, array('redirection' => 0));
    \$code = (int) wp_remote_retrieve_response_code(\$res);
    if (\$code !== 200) { \$out[] = array('id' => \$p->ID, 'type' => \$p->post_type, 'url' => \$url, 'status' => \$code, 'location' => wp_remote_retrieve_header(\$res, 'location')); continue; }
    \$body = wp_remote_retrieve_body(\$res);
    \$doc  = new DOMDocument();
    \$doc->loadHTML('<?xml encoding=\"utf-8\" ?>' . \$body);
    libxml_clear_errors();
    \$xp = new DOMXPath(\$doc);

    \$canonical = '';
    foreach (\$xp->query('//link[@rel=\"canonical\"]') as \$n) { \$canonical = \$n->getAttribute('href'); }

    \$og = '';
    foreach (\$xp->query('//meta[@property=\"og:locale\"]') as \$n) { \$og = \$n->getAttribute('content'); }

    \$og_title = '';
    foreach (\$xp->query('//meta[@property=\"og:title\"]') as \$n) { \$og_title = \$n->getAttribute('content'); }

    \$og_url = '';
    foreach (\$xp->query('//meta[@property=\"og:url\"]') as \$n) { \$og_url = \$n->getAttribute('content'); }

    \$robots = '';
    foreach (\$xp->query('//meta[@name=\"robots\"]') as \$n) { \$robots = strtolower(\$n->getAttribute('content')); }

    \$hreflang = array();
    foreach (\$xp->query('//link[@hreflang]') as \$n) { \$hreflang[\$n->getAttribute('hreflang')] = \$n->getAttribute('href'); }

    \$site_name = '';
    foreach (\$xp->query('//meta[@property=\"og:site_name\"]') as \$n) { \$site_name = \$n->getAttribute('content'); }

    \$title = '';
    foreach (\$xp->query('//title') as \$n) { \$title = trim(\$n->textContent); }

    \$ld = array();
    foreach (\$xp->query('//script[@type=\"application/ld+json\"]') as \$n) { \$ld[] = trim(\$n->textContent); }

    \$html = \$doc->getElementsByTagName('html')->item(0);

    \$out[] = array(
        'id'        => \$p->ID,
        'type'      => \$p->post_type,
        'url'       => \$url,
        'status'    => 200,
        'is_front'  => in_array(\$p->ID, \$fronts, true),
        'robots'    => \$robots,
        'html_lang' => \$html ? \$html->getAttribute('lang') : '',
        'canonical' => \$canonical,
        'og_locale' => \$og,
        'hreflang'  => \$hreflang,
        'og_site_name' => \$site_name,
        'og_title'     => \$og_title,
        'og_url'       => \$og_url,
        'title'        => \$title,
        'json_ld'      => \$ld,
    );
}
libxml_use_internal_errors(\$prev);
echo wp_json_encode(\$out);
"
```

An entry whose `status` is not 200 has no head to compare. Leave it out of every check below and
say how many there were. A cart or checkout page that redirects while the cart is empty is normal.
When no entry has `status` 200, these checks are `UNMEASURED` ("needs the public URL: no sampled
page answered 200").

1. **SEO-038** — `canonical` must equal the post's own `url` (compare with `untrailingslashit()`).
   A paginated page canonicalising to page 1 is allowed; anything else pointing at a different
   post is the finding. Rank Math and Yoast print no canonical on a noindexed page, so an empty
   `canonical` with `noindex` in `robots` is not a finding. When `blog_public` is `0` that is
   every page. On a local or staging site report SEO-038 `UNMEASURED` ("needs production: the
   local copy is noindexed"); on production `blog_public` itself is the finding (SEO-027).
2. **SEO-040** — for every `hreflang` href, `url_to_postid()` then `get_post_status()` must be
   `publish`. A hreflang to a draft or a 404 is worse than no hreflang. `url_to_postid()` returns
   `0` for the front page, a language home and every archive, the shop page included, so `0` alone
   is never the finding: request that URL once and report it only when it answers 404 or 410.
3. **SEO-041** — hreflang must be reciprocal: if A's snapshot lists B, B's snapshot must list A.
   Same code, INFO: a page whose snapshot has `hreflang` alternates but no `x-default` one
   (Polylang prints it on the front page only; the fix is the `pll_rel_hreflang_attributes`
   filter in `skills/wp-polylang/SKILL.md`).
   The sample cap can split a pair, so a counterpart that is simply not in the sample is not a
   finding — fetch that one URL before reporting a broken pair.
4. **SEO-042 / SEO-043** — skip both unless `pll_get_post_language()` exists and
   `count(pll_languages_list()) > 1`. Expected mapping is Polylang's own:
   `html_lang` = `str_replace('_', '-', pll_get_post_language($id, 'locale'))`,
   `og_locale` = `pll_get_post_language($id, 'locale')` verbatim (`es_ES`, `en_US`, `pt_BR`).
   A mismatch means the theme or another plugin is overriding Polylang's locale filter.
   When the function returns `false` or an empty value, there is nothing to compare: leave the entry
   out. All the content of a type Polylang does not translate is like that. In a translated type
   the missing language is SEO-045.
5. **SEO-051** — `og:site_name` is the signal that decides whether an engine prints the brand
   or the bare domain. Absent or empty on any sampled post is the finding. Report which posts.
6. **SEO-052** — the brand is one entity, so every place it is written must say the same thing.
   Read the option side once and compare it against the snapshot:

   ```bash
   $WP eval "
   \$o = (array) get_option('rank-math-options-titles', array());
   echo wp_json_encode(array(
       'blogname'               => get_bloginfo('name'),
       'separator'              => isset(\$o['title_separator']) ? \$o['title_separator'] : '-',
       'website_name'           => isset(\$o['website_name']) ? \$o['website_name'] : '',
       'website_alternate_name' => isset(\$o['website_alternate_name']) ? \$o['website_alternate_name'] : '',
       'knowledgegraph_name'    => isset(\$o['knowledgegraph_name']) ? \$o['knowledgegraph_name'] : '',
   ));
   "
   ```

   It is a finding when any non-empty option value disagrees with `blogname`; when the
   `<title>`'s brand segment — the part after the last `title_separator` — disagrees with
   `og:site_name` (the front page, `is_front`, puts the brand first and the tagline last, so there
   it is a finding only when no segment matches); when the schema `WebSite.name` in `json_ld` disagrees with either; or when
   `website_alternate_name` equals `website_name`, which tells an engine nothing while
   occupying the slot a real alternate name would use. An ampersand written one way in the
   title and another in the option (`A&B` vs `AB`) is exactly this finding, not a typo to
   overlook. Name every value that disagrees and quote what it holds — "the names are
   inconsistent" is not actionable.
7. **SEO-069** — gate first: `N/A` ("no WooCommerce") when `site.commerce` is `none`, `N/A`
   ("no multi-currency plugin") when no such plugin is active, same as
   `wp-audit-performance.md` PERF-065. This is its own LIVE request pair against the confirmed
   production host, not a reuse of the rendered-head/`json_ld` snapshot above: that snapshot is
   a bulk *local* self-fetch of a capped sample over `$WP eval`, run against whatever host
   WP-CLI points at — the clone, per Step 2.3 — so it cannot stand in for a production,
   cache-sensitive read, and this plugin has no mechanism for one subagent to hand a live
   result to another. Request the same product URL twice, selecting a different one of the
   store's currencies each time (cookie, session or `?currency=`, whichever the active plugin
   uses) — two production requests of its own, in addition to PERF-066's and PERF-067's, not a
   reuse of them — and read the `Product`/`Offer` node's `price` and `priceCurrency` straight
   out of each response's JSON-LD. Compare the two: the fix for the underlying cache-key
   problem is PERF-065/PERF-067's, this code exists only because the same cached response that
   serves a stale visible price also carries the schema, and a reader who fixes the visible
   price without knowing the structured data is equally stale ships a page that still lies to
   a crawler after it stopped lying to a person. Needs the production host; `UNMEASURED`
   ("needs the public URL") without one.
