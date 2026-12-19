#!/usr/bin/env bash
# Project working docs: /wp-init writes docs/PENDIENTES.md, HISTORIAL.md and DECISIONES.md, and
# docs/ is also where /wp-context reads client documents from. Without an explicit skip,
# /wp-context synthesized a past session's notes into the scope manifest as requirements, and
# wp-init Step 8 dispatched it on every project because docs/ now always exists.
# Each assertion pins the normative sentence, not just a file name that could survive elsewhere.
# shellcheck disable=SC2016 # the pinned sentences contain literal backticks
set -euo pipefail
cd "$(dirname "$0")/../.."
. tests/lib/assert.sh

t=skills/wp-init-run/references/claude-md.md
for f in PENDIENTES.md HISTORIAL.md DECISIONES.md; do
  need_token "$t" "- \`docs/$f\` — " "the generated CLAUDE.md does not list docs/$f under Project docs"
done
need_token "$t" 'Then create the three working docs if they do not exist (never overwrite)' \
  "Step 7 no longer creates the working docs, or may overwrite them"
need_token "$t" 'earlier months move to `docs/historial/AAAA-MM.md`' "the monthly history rotation is gone"

# grep -F treats a newline in the pattern as two patterns, so each line is pinned on its own.
need_token agents/wp-context.md "Work through every file in the \`docs/\` folder given to you, **except the project's own working" \
  "the wp-context agent reads every docs/ file again"
need_token agents/wp-context.md 'docs**: `PENDIENTES.md`, `HISTORIAL.md`, `DECISIONES.md`, the `historial/` and `decisiones/`' \
  "the wp-context agent no longer lists the working docs it skips"
need_token agents/wp-context.md '**`docs/` holds only the working docs** above → same as no folder' \
  "the wp-context agent lost its only-working-docs exit"
need_token commands/wp-context.md 'If nothing else is in the folder: print "No client docs in <path> — nothing to extract." and exit 0.' \
  "/wp-context no longer exits when docs/ holds only working docs"
need_token commands/wp-init.md 'If `docs/` holds only those working docs, skip this step silently.' \
  "wp-init Step 8 runs /wp-context on a docs/ that holds only working docs"
need_token commands/wp-init.md 'Check if a docs folder with client documents exists in the project root' \
  "wp-init Step 8 is gated on docs/ existing instead of on client documents"
! grep -Fq 'If docs directory exists, run `/wp-context`' commands/wp-init.md \
  || fail "wp-init Step 8 still runs /wp-context whenever docs/ exists"

echo PASS
