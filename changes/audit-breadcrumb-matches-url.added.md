- **The SEO audit compares the breadcrumb with the page's URL and with its schema (SEO-073,
  SEO-074).** It only looked for a breadcrumb and a `BreadcrumbList` being present, so both passed
  whatever they said. On a real store the URL took the item's deepest term and the breadcrumb took
  `get_the_terms()[0]`, the alphabetical one: an item filed under two terms would show one branch in
  the address and another on the page. No item had two terms on the day of the audit, so no page
  showed it. SEO-073 measures the served pages in `bin/head-sweep.mjs`; SEO-074 reads the code and
  reports the two separate rules before the first item shows them. Where the terms sit
  at the root of the site and the two paths share no first segment, SEO-073 is INFO, and only
  between branches that other pages confirm.
