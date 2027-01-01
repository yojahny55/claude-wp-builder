- **The GEO auditor no longer reads a redirect as a page.** Its snapshot followed redirects, so an
  empty cart or checkout page was stored with the head of another page. It now records the redirect
  and leaves that entry out of the head checks.
