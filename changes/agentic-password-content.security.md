- **The agentic surfaces no longer publish content that has a password.** `llms.txt`,
  `llms-full.txt`, the per-area files, `pricing.md` and the FAQ JSON-LD included protected pages,
  posts and products, in full text in `llms-full.txt`. Sites already built keep the old
  `inc/agentic.php`: run `/wp-audit --fix` on GEO or copy the template again.
