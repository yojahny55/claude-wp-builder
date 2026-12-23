- **`link-sweep.mjs --report-redirects`.** The sweep said that a link redirects and where it
  ends, so a two-step chain, a hop that drops `https` for `http` and a temporary `302` left in
  place of a `301` all read the same, and a migration's redirect map could not be checked from
  it. The flag adds a `redirects` list with every hop of each redirected link and the flags
  `chain`, `loop`, `downgrade`, `temporary`, `dead-target` and `unfinished`. It sends no extra
  request, and without it the output does not change.
