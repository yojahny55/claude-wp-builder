- **`prod-gate.sh --report`.** After an audit nobody could say what the production host had
  received: the gate kept a lock, a time stamp and a blocked flag, and no history. It now logs
  each command it handles, by program name and never with its arguments, and `--report` sums per
  host the commands sent, those refused because the host was blocked or busy, the seconds spent
  waiting, pacing and running, and the block with its time and reason. `/wp-audit` runs it once
  at Step 8 and puts it in the report's Scope and coverage section. It counts commands, not
  requests.
