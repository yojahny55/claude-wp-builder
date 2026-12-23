- **The report no longer prints the agents' own notes.** Whatever an agent wrote in `notes` about how
  the scan went landed in the client's "Scope and coverage", in the agent's language. Those notes now
  stay in the console and in the sidecar (`agent_notes`). What the reader has to know goes in the new
  `scope_notes`, printed like `vendor_notes`. A paragraph added with `--rerender --notes` was lost on the
  next `--rerender`, and is now kept. A Spanish report also said "same cause" for folded findings, and now says "misma causa".
