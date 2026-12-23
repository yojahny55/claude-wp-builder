- **`/wp-demo-verify --baseline <findings.json>` fails only on what is new.** On a site with old
  defects every walk exited 1, before a change and after it, so the exit code said nothing about
  the change. Given the `findings.json` of an earlier walk, known findings are printed as `[known]`
  and counted, fixed ones are listed, and only a new blocking finding exits 1. A file walked with
  other widths, positions or flags is refused, and so is the file the walk is about to overwrite.
  `findings.json` now records how it was walked. Commands that gate a new build never pass the flag.
