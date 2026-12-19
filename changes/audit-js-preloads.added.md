- **The performance audit finds images preloaded from JavaScript (PERF-079).** A script that runs
  `new Image().src` on page load downloads photos that are in no `src` or `srcset`, so the lazy
  loading and responsive image checks passed while one line was fetching 920 of the 1,440 KB of a
  home page, desktop and phone versions both. The check reads what starts the preload and which
  files it asks for, and confirms it in the browser when there is one.
