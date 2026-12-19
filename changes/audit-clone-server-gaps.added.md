- **A clone audit names the server checks nobody has measured.** HTTP version (PERF-080), browser
  cache of static files (PERF-081) and TTFB (PERF-082) are now checks of their own, measured only
  against the confirmed public URL and reported `UNMEASURED` ("needs the public URL") without one.
  They used to be a single "local server only" note, so a project audited only on its clone looked
  finished while the public site ran on HTTP/1.1 with a first byte of several seconds.
