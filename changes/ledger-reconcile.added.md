- **`bin/audit-report.mjs --reconcile` writes the audit ledger from the run.** With `--run` or
  `--agents` it moves every entry by the rules of `ledger.md`: new, still failing, resolved only
  when the run lists that check as executed, and `accepted` never. Before, a render did not touch
  the ledger and Step 7.5 asked the model to edit it by hand; on one re-audit fifteen entries had
  to be moved with a throwaway script. Without the flag nothing changes.
