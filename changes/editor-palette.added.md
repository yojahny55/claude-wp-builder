- **The block editor offers the site's own colours.** A generated Tailwind theme kept its palette in
  the `@theme` block, which the editor never reads, so whoever edited a page was offered
  WordPress's default swatches and typed the brand colour by hand. `bin/editor-palette.mjs` writes
  those tokens to `inc/editor-palette.php`, the theme registers them, `/wp-init` generates the file
  and `/wp-finalize` fails when it is out of date. It is a theme support and not a `theme.json`,
  because one changes the markup core prints for group blocks. New themes only.
