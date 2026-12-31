# Breadcrumbs

Part of the `wp-audit-seo-standards` skill; section numbers match its SKILL.md.

## 10. Breadcrumb Integration Code

### PHP Function

```php
function prefix_breadcrumbs() {
    // Not on the front page, and not on a 404: the trail says WHERE YOU ARE, and a
    // 404 is not a place. Rank Math builds an "Error 404" crumb for it, which only
    // restates the heading already on screen.
    if (is_front_page() || is_404()) return;
    echo '<nav class="breadcrumbs" aria-label="Breadcrumb">';
    if (function_exists('rank_math_the_breadcrumbs')) {
        rank_math_the_breadcrumbs();
    } else {
        echo '<a href="' . esc_url(home_url('/')) . '">Home</a>';
        echo ' &raquo; ';
        if (is_singular()) { the_title(); }
        elseif (is_archive()) { the_archive_title(); }
        elseif (is_search()) { echo 'Search results'; }
        elseif (is_404()) { echo 'Page Not Found'; }
    }
    echo '</nav>';
}
```

### One function chooses the term

When the URL holds a term (`/<taxonomy>/<term>/<item>/`), the breadcrumb must show that same
term. `get_the_terms()` sorts by name, so `$terms[0]` is the alphabetical one: it matches the URL
while each item has one term and stops matching the day an editor ticks a second one. Choose the
term in one function and call it from the permalink filter and from the breadcrumb:

```php
// The SEO plugin's primary term; without one, the deepest.
function prefix_main_term( int $post_id, string $taxonomy ): ?WP_Term {
    $terms = get_the_terms( $post_id, $taxonomy );
    if ( ! is_array( $terms ) || ! $terms ) return null;
    $primary = (int) get_post_meta( $post_id, 'rank_math_primary_' . $taxonomy, true );
    if ( ! $primary ) $primary = (int) get_post_meta( $post_id, '_yoast_wpseo_primary_' . $taxonomy, true );
    $best  = null;
    $depth = -1;
    foreach ( $terms as $term ) {
        if ( $term->term_id === $primary ) return $term;
        $d = count( get_ancestors( $term->term_id, $taxonomy, 'taxonomy' ) );
        if ( $d > $depth ) { $depth = $d; $best = $term; }
    }
    return $best;
}
```

Where WordPress or WooCommerce builds the URL (`%category%`, `%product_cat%`), do not add a
second rule: take the term from the permalink they return. Terms that say where an item is or how
it is sold (a warehouse, a clearance) and not what it is should never win; leave them out before
choosing.

### Breadcrumb CSS

```css
.breadcrumbs {
    padding: 12px 0;
    font-size: 0.875rem;
    color: #6b7280;
}
.breadcrumbs a {
    color: #3b82f6;
    text-decoration: none;
    /* 24x24 target (WCAG 2.2 AA 2.5.8), a home icon included, without moving the text:
       the padding and the equal negative margin cancel out in the layout. */
    display: inline-block;
    padding: 4px;
    margin: -4px;
}
.breadcrumbs a:hover {
    text-decoration: underline;
}
.breadcrumbs .separator {
    margin: 0 0.5rem;
    color: #9ca3af;
}
```

### Enable Breadcrumbs in Rank Math

```bash
$WP eval "
\$opts = (array) get_option('rank-math-options-general', []);
\$opts['breadcrumbs'] = 'on';
update_option('rank-math-options-general', \$opts);
echo 'Breadcrumbs enabled.';
"
```
