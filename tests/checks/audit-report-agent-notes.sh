#!/usr/bin/env bash
# An audit's report printed the agents' own notes ("the first command timed out, retried") in the
# client's "Scope and coverage", and a Spanish report said "same cause". An agent's `notes` now stay
# out of both documents, in the sidecar and the console; `vendor_notes` are still printed.
set -euo pipefail
. "$(dirname "$0")/../lib/assert.sh"
cd "$(dirname "$0")/../.." || exit 1
require_tool node

r=bin/audit-report.mjs
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/agents"
cat > "$tmp/agents/wp-audit-security.json" <<'JSON'
{"category":"security","checks_executed":["SEC-001","SEC-004"],
 "findings":[
  {"check":"SEC-001","status":"FAIL","severity":"WARNING","ownership":"code","resource":"site","message":"uno","root_cause":"x"},
  {"check":"SEC-004","status":"FAIL","severity":"INFO","ownership":"code","resource":"site","message":"dos","root_cause":"x"}],
 "scope_notes":["Confirmar en producción."],
 "vendor_notes":["vendor notes: shop-addons 14 pattern hits"],
 "notes":["the first command timed out"]}
JSON
echo '{"site":"s","date":"2026-01-02","notes":["Medido en la copia local."]}' > "$tmp/run.json"
for lang in es en; do
  out="$tmp/$lang"
  node "$r" --run "$tmp/run.json" --agents "$tmp/agents" --lang "$lang" --format both --out "$out" --site-root "$tmp" > "$tmp/$lang.log" \
    || fail "the render failed ($lang)"
  for f in "$out"/*.md "$out"/*.html; do
    if grep -Fq 'the first command timed out' "$f"; then fail "$f prints an agent's own note"; fi
    grep -Fq 'shop-addons 14 pattern hits' "$f" || fail "$f lost the vendor notes"
    grep -Fq 'Confirmar en producción.' "$f" || fail "$f lost an agent's scope note"
    grep -Fq 'Medido en la copia local.' "$f" || fail "$f lost the run's notes"
  done
  grep -Fq 'the first command timed out' "$tmp/$lang.log" || fail "the console does not show the agent's note ($lang)"
  grep -Fq '"agent_notes"' "$out/informe-2026-01-02.json" || fail "the sidecar does not keep the agent's note ($lang)"
done
for f in "$tmp"/es/*.md "$tmp"/es/*.html; do
  grep -Fq 'misma causa: SEC-004 site' "$f" || fail "$f does not translate the folded checks"
  if grep -Fq 'same cause' "$f"; then fail "$f says \"same cause\" in Spanish"; fi
done
grep -Fq 'same cause: SEC-004 site' "$tmp"/en/*.md || fail "the English report lost the folded checks"

# A re-render keeps the note in the sidecar and out of the document, and a paragraph added with
# --notes survives the next one. A corrected file replaces what the first one added.
for text in 'Nota con errata.' 'Nota para el lector.'; do
  echo "$text" > "$tmp/extra.txt"
  node "$r" --rerender --notes "$tmp/extra.txt" --lang es --format both --out "$tmp/es" --site-root "$tmp" --ledger "$tmp/none.json" > /dev/null || fail "--rerender --notes failed"
done
node "$r" --rerender --lang es --format both --out "$tmp/es" --site-root "$tmp" --ledger "$tmp/none.json" > /dev/null || fail "--rerender failed"
grep -Fq '"agent_notes"' "$tmp/es/informe-2026-01-02.json" || fail "--rerender drops the agent's note from the sidecar"
if grep -Fq 'the first command timed out' "$tmp"/es/*.md; then fail "--rerender prints the agent's note"; fi
[ "$(grep -Fc 'Nota para el lector.' "$tmp/es/informe-2026-01-02.md")" = 1 ] || fail "a paragraph added with --notes is lost or repeated on the next --rerender"
if grep -Fq 'Nota con errata.' "$tmp/es/informe-2026-01-02.md"; then fail "a corrected --notes file leaves the old paragraph in the report"; fi

d=skills/wp-audit-run/references/dispatch.md
need_token "$d" '"scope_notes": [' "$d does not ask the agents for scope_notes"
for f in skills/wp-audit-standards/references/sec-procedures-mail-dns.md skills/wp-audit-standards/references/sec-procedures-consent.md agents/wp-audit-a11y.md bin/store-audit.mjs; do
  need_token "$f" 'scope_notes' "$f writes a caveat for the reader where the report does not print it"
done
need_token "$d" 'Report language:' "$d does not tell the agents the language of what the report prints"
need_token agents/wp-audit-store.md 'Report language' "the store agent returns the tool's English notes to a report in another language"
need_token "$d" '"vendor_notes": [' "$d does not ask the agents for vendor_notes"
need_token "$d" 'never `notes`' "$d does not tell the agents that notes are not printed"
need_token skills/wp-audit-run/references/deliverable.md '`agent_notes`' "deliverable.md does not say where the agents' notes go"
echo PASS
