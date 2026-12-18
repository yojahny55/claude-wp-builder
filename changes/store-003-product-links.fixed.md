- **STORE-003 and `/wp-woo-verify` no longer report an empty shop on a custom theme.** The
  `shop` check counted WooCommerce's loop markup (`type-product` post classes), so a theme
  printing its own product cards got a false CRITICAL "published, none on the shop page". It now
  counts the links on the shop page whose href is the permalink of a published product
  (WordPress supplies the permalink list, so a custom permalink base works; hrefs are compared
  without scheme, host, query or trailing slash, one hit per product). Zero linked products still
  fails; with no permalink list the old markup count runs, and the output says so.
