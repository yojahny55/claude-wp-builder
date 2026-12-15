#!/usr/bin/env bash
# A multi-page demo gives every page its own stylesheet, so `.cert`, `.play` or `.crumbs` can
# mean something different per page. In the theme those files compile into ONE bundle and a
# rule with no page scope reaches every page. The parity gate's collision scan was a paragraph
# asking the model to grep for it, and on a real build it missed about ten leaks (collapsed
# logos, a play button 43px off, wrong phone padding), each found by hand days later.
# bin/css-leak-check.mjs is the deterministic version; parity-static.md runs it and
# agents/wp-tailwind.md says to scope page rules, with their modifiers, from the start.
set -euo pipefail
cd "$(dirname "$0")/../.."
. tests/lib/assert.sh
require_tool node

tool=bin/css-leak-check.mjs
fx=tests/fixtures/css-leak-check

set +e; out=$(node "$tool" "$fx/bad"); code=$?; set -e
[ "$code" -eq 1 ] || fail "$tool exited $code on $fx/bad, expected 1"
for want in \
  'FAIL: page-a.css:2 vs page-b.css:2 [collision] .cert: display flex != grid' \
  'FAIL: page-a.css:6 vs page-b.css:4 [collision] .cert in @media (min-width:768px): gap' \
  'FAIL: page-a.css:8 vs page-b.css:6 [collision] .play: transform' \
  'FAIL: page-d.css:1 vs page-e.css:1 [collision] .flag: color red !important != red' \
  'WARN: page-a.css:4 vs page-b.css:7 [collision] .crumbs' \
  'page-c.css:3 vs page-c.css:2 [modifier] .page-c .tile (scoped: .page-c) now outranks .tile.is-open' \
  'page-c.css:3 vs page-c.css:4 [modifier] .page-c .tile (scoped: .page-c) now outranks .tile--wide' \
  'page-f.css:1 vs page-f.css:2 [modifier] .page-f .badge (scoped: .page-f) now outranks .badge--wide'; do
  grep -Fq "$want" <<<"$out" || fail "$tool missed: $want
$out"
done
[ "$(grep -c '^FAIL: .*\[' <<<"$out")" -eq 7 ] || fail "$tool reported something beyond the seven seeded failures:
$out"
# .tile:hover ties the scoped base and comes after it; .page-c .card--wide is scoped: neither is a leak.
grep -Fq '.tile:hover' <<<"$out" && fail "$tool flagged a state that wins by order"
grep -Fq 'card--wide' <<<"$out" && fail "$tool flagged a scoped modifier"

# A fluid root font-size makes 1rem != 16px: rem and px are different units there, and decimals
# of the same rem value are still one value. @media spacing is not a difference (a query ignores
# the root font-size), and an !important modifier is not outranked by a scoped base, unless
# the base is !important too (bad/page-f.css): then specificity decides again.
set +e; out=$(node "$tool" "$fx/bad-fluid"); code=$?; set -e
[ "$code" -eq 1 ] || fail "$tool exited $code on 1rem vs 16px under a fluid root, expected 1"
grep -Fq 'padding 1rem != 16px' <<<"$out" || fail "$tool did not compare rem and px as different under a fluid root:
$out"
grep -Fq 'root font-size is not 16px' <<<"$out" || fail "$tool did not say the root is fluid"
set +e; out=$(node "$tool" "$fx/good-fluid"); code=$?; set -e
[ "$code" -eq 0 ] || fail "$tool flagged 1.17188rem vs 1.171875rem under a fluid root (via a custom property):
$out"
grep -Fq 'chip--wide' <<<"$(node "$tool" "$fx/good")" && fail "$tool flagged an !important modifier"

set +e; node "$tool" "$fx/bad" --strict >/dev/null; code=$?; set -e
[ "$code" -eq 1 ] || fail "$tool --strict exited $code with a warning present, expected 1"

# The corrected fixture: scoped rules under different parents, equal values written
# differently, a base file overridden under a scope, @font-face and @keyframes defined twice,
# other media contexts. The one WARN is a bare rule against a scoped one, which does not fail.
set +e; out=$(node "$tool" "$fx/good"); code=$?; set -e
[ "$code" -eq 0 ] || fail "$tool flagged the corrected fixture:
$out"
grep -q '^FAIL' <<<"$out" && fail "$tool printed a FAIL on the corrected fixture"

set +e; node "$tool" /nonexistent >/dev/null 2>&1; code=$?; set -e
[ "$code" -eq 64 ] || fail "$tool on a missing dir exited $code, expected 64 (usage)"
empty=$(mktemp -d); trap 'rm -rf "$empty"' EXIT
set +e; node "$tool" "$empty" >/dev/null 2>&1; code=$?; set -e
[ "$code" -eq 2 ] || fail "$tool on a directory with no CSS exited $code, expected 2 (could not measure)"

# Wiring: the gate runs the tool and keeps the scope nuance; the author agent scopes from the start.
grep -Fq 'bin/css-leak-check.mjs' skills/wp-finalize-run/references/parity-static.md \
  || fail "parity-static.md item 2 does not run css-leak-check.mjs"
grep -Fq 'different page-scoped parents' skills/wp-finalize-run/references/parity-static.md \
  || fail "parity-static.md lost the nuance that a shared class under different page-scoped parents is not a collision"
grep -Fq 'Scope page-specific rules under the page' agents/wp-tailwind.md \
  || fail "agents/wp-tailwind.md does not say to scope page-specific rules, with their modifiers, from the start"

echo PASS
