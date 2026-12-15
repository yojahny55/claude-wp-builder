# wp-template — PHP traps that fail silently or only with certain data

The `wp-template` agent reads this for every template it writes. The first four are gated by
`node "${CLAUDE_PLUGIN_ROOT}/bin/theme-template-check.mjs" <theme-dir>` (rules `arbitrary`,
`globals`, `sprintf`, `wpdate`); the last one no static rule can see.

## Contents

1. PHP inside a Tailwind arbitrary value
2. A WordPress global assigned at the top of a main template
3. `sprintf()` with an editable format
4. `wp_date()` of a zoneless `strtotime()`
5. The bilingual field helper inside a loop needs the post ID

## 1. PHP inside a Tailwind arbitrary value

`class="[--w:<?php echo $w; ?>]"` or `w-[<?php echo $w; ?>px]` is never compiled: Tailwind
reads the source file, not the rendered page, so it sees no value and emits nothing. A script
reading `el.style` does not see it either. Put the value in a custom property and let the
utility read it:

```php
<div class="w-(--w)" style="--w:<?php echo (int) $w; ?>%">
```

PHP outside the brackets (`card--<?php echo esc_attr( $mod ); ?>`) is a BEM modifier, not a
Tailwind value, and stays a `CANNOT VERIFY` note.

## 2. A WordPress global assigned at the top of a main template

`index`, `home`, `front-page`, `page*`, `single*`, `archive*`, `taxonomy*`, `category*`, `tag*`,
`author*`, `date`, `search`, `404` and `page-templates/*.php` run at global scope, so
`$pages = $wp_query->max_num_pages;` writes the global that `the_post()` and
`setup_postdata()` overwrite (`$id $authordata $currentday $currentmonth $page $pages
$multipage $numpages $post`). An archive pager that counted from `$pages` never ended once the
loop started. Name the variable with the theme prefix, or do the work in a function, where it is
local. `foreach ( $items as $post ) { setup_postdata( $post ); … }` and `global $post;` are the
documented idioms and are not flagged. `header`, `footer`, `sidebar` and `comments` templates are
loaded by `load_template()`, a function, so `$pages` and friends are local there; only `$id`,
`$post`, `$posts` and `$wp_query` are checked in them.

## 3. `sprintf()` with an editable format

`sprintf( get_field( 'label' ), $n )` throws a `ValueError` on PHP 8 as soon as an editor types
`100%` or `50% off`, and the page goes down. Never hand an editable string to `sprintf`,
`printf`, `vsprintf` or `vprintf` as the format. Fill the placeholders you know:

```php
echo esc_html( str_replace( '{count}', (string) $n, (string) prefix_get_field( 'label', $id ) ) );
```

## 4. `wp_date()` of a zoneless `strtotime()`

WordPress sets PHP's zone to UTC, so `strtotime( '2026-03-05' )` is midnight UTC and
`wp_date( 'j F', … )` prints the 4th anywhere west of UTC. For a date-only value use
`wp_date( 'j F', strtotime( $d . ' 12:00:00 UTC' ) )`, or build a `DateTimeImmutable` with
`wp_timezone()`. `date_i18n()` is not affected.

## 5. The bilingual field helper inside a loop needs the post ID

Inside ANY loop (`WP_Query`, a card grid, a repeater of posts) pass the post ID to the helper:
`prefix_get_field( 'subtitle', get_the_ID() )`. Without an ID it resolves to the queried
object, so on the front page every card reads the front page's own field and the cards all
show the same text. No static rule can see this, because the call is valid either way.
