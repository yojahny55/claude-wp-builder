- **The craft family lint no longer loses rules after a glob.** It kept its own copy of the comment
  reader fixed in 1.48.0, so `@source "../inc/*.php"` still opened a comment that ran to the next
  `*/`, and a page with glass or rounded cards could report none. It now uses the shared reader.
