- **The audit ledger keeps the evidence of a folded finding, and an accepted defect is not called
  resolved.** Findings that share a `root_cause` fold into one, and only `check` and `resource`
  of the others survived, so their ledger entries were written with `evidence: null`. They now
  carry their own severity, evidence and count. The comparison also listed a finding as resolved
  when the same check was accepted in the ledger under a differently worded resource; it is now
  listed apart. A counted ledger entry with no `population` was closed by a count over any set,
  even one that still failed; it now needs a complete count with zero failing.
