- **SEC-040 is a `WARNING` on a local clone.** The audit's severity ceiling already capped what is
  read from a copy's database, but the check's own procedure and catalog row said `CRITICAL` with no
  exception, so a copy's stored gateway key led the report as critical. It now says `confirm on prod`.
