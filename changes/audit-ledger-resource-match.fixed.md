- **Same defect, different resource name no longer resolves and re-adds.** The report's
  comparison and `--reconcile` keyed on the resource exactly as written, so `SEC-021` under
  `site` one run and under a URL the next (or `SEO-052` under two different options) was
  counted resolved and new at once (76 "resolved" on one real run, 71 after the normalisation and the site-scoped pairing). They now
  compare a normalised resource (scheme, trailing slash, host case, the site's own URL equal
  to `site`) and treat a site-scoped check (`site`, an option id) with one open entry and one finding as one defect, never pairing page-scoped resources or accepted entries: the entry
  keeps its identity and resource and `--reconcile` prints `matched`. Checks with several
  entries still match by identity.
