- **The GEO auditor checks every public post type.** Its rendered-head snapshot took posts and pages
  only, so GEO-A06 to GEO-A08 and GEO-A25 never saw a product or the types `/wp-cpt` registers. It
  now adds up to 10 of each. GEO-A07 does not count the `seller` that WooCommerce nests in every
  `Offer` as a second identity block.
