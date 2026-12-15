- **`audit-report.mjs --accept`, `--unaccept` and `--mark-fixed` can name a resource that contains a comma.**
  The value was split on every comma, so a finding on a CSS selector list or a font stack could not be
  addressed; the only way out was the bare check id, which marks every entry of that check. The value is now
  matched against the ledger and the newest report before it is split (longest run of consecutive pieces that
  forms a known id wins, also inside a comma-separated list), and repeating the flag still works. An unknown id
  still refuses and writes nothing, and the refusal now lists the ids the ledger holds for that check, so a
  wrong resource suffix no longer costs a whole list.
