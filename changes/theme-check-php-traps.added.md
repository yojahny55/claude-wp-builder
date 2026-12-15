- **`theme-template-check.mjs`: four PHP traps that shipped silently.** New rules `arbitrary`,
  `globals`, `sprintf` and `wpdate`. Before, PHP inside the brackets of a Tailwind class
  (`w-[<?php … ?>px]`) only printed `CANNOT VERIFY` although it is never compiled; a main
  template assigning `$pages`, `$id`, `$post`… at top level was accepted although
  `the_post()` overwrites them (an archive pager counted from `$pages` never ended);
  `sprintf()` with a format read from an editable field was accepted although an editor typing
  `100%` takes the page down on PHP 8; and `wp_date( $f, strtotime( $date ) )` was accepted
  although a date-only value prints the previous day west of UTC. The wp-template agent gets a
  short "PHP traps" section and `references/template-php-traps.md`, which also covers the one
  trap no static rule sees: the bilingual field helper inside a loop needs the post ID.
