- **A new Polylang counterpart keeps its source's date, stickiness and terms.** `pll-import.php`
  created translations with `wp_insert_post()` and only copied the author, so every translation
  got its creation moment (the second language's home, blog and news listed in another order and
  showed another date), the translation of a sticky post was not sticky, and every translated
  post sat in "Uncategorized" while a translated custom post type had no term, leaving its
  filters empty. A new counterpart now takes `post_date` and `post_date_gmt`, the sticky state,
  and the translated counterparts (`pll_get_term`) of the source's terms for each translated
  taxonomy, or the same terms for an untranslated one; terms are mapped after the run's term
  items so one translated in the same manifest is found. An existing translation is never
  touched. Polylang's own `language` and `post_translations` taxonomies are never copied (that sends the
  counterpart back to the source language). `/wp-seed`'s Polylang counterpart recipe states the same three points.
