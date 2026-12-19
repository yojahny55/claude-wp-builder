- **`/wp-init` creates the project's working docs, and `/wp-context` no longer reads them.**
  The generated `.claude/CLAUDE.md` gains a `## Project docs` section, and Step 7 creates
  `docs/PENDIENTES.md` (status and open work), `docs/HISTORIAL.md` (dated log, current month,
  earlier months in `docs/historial/AAAA-MM.md`) and `docs/DECISIONES.md` (decisions and their
  reasons), with line limits. Before, sessions appended status and dated notes to
  `.claude/CLAUDE.md`, which every agent reads first, until it reached hundreds of lines. Because
  `docs/` is also the client-documents folder, `/wp-context` and `/wp-init` Step 8 now skip those
  files: otherwise past notes would be read as scope.
