- **The SEO auditor checks every public post type.** Its rendered-head snapshot took posts and pages
  only, so SEO-038, SEO-040 to SEO-043, SEO-051 and SEO-052 never saw a product or the types
  `/wp-cpt` registers. It now adds up to 10 of each, under a cap per type, so a large catalogue does
  not push the pages out of the sample. SEO-045 and SEO-046 read every type Polylang translates. The
  two Polylang locale checks leave out content with no language.
