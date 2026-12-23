- **A defect the suite measured and an agent inferred is one row again.** `--merge` keeps the
  measured copy, but with `--agents`, as `/wp-audit` runs it, the merge happened before the agents'
  reports were read, so both copies were printed and counted. The measured one now stays, with a
  note in its evidence and the root cause the agent gave it.
