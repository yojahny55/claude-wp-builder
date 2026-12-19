#!/usr/bin/env bash
# Two gaps of audits run on a local clone. A `new Image()` preload on page load fetched 920 of the
# 1,440 KB of a home page and no check looked at it (PERF-079). And HTTP version, static-file
# cache and TTFB were one "local server only" note, so nobody saw they had never been measured
# (PERF-080 to PERF-082): they must be UNMEASURED rows, never PASS or N/A.
set -euo pipefail
cd "$(dirname "$0")/../.."
. tests/lib/assert.sh

A=agents/wp-audit-performance.md
P=skills/wp-audit-standards/references/perf-procedures-runtime.md
C=skills/wp-audit-run/references/site-context.md

index=$(grep -F 'perf-procedures-runtime.md' "$A")
for id in 079 080 081 082; do
  [ "$(grep -c "^| PERF-$id |" "$A")" = 1 ] || fail "PERF-$id must be tabulated exactly once"
  grep -Fq "PERF-$id" <<<"$index" || fail "the procedures index does not send PERF-$id to its file"
done

row=$(grep -F '| PERF-079 |' "$A")
grep -Fq 'new Image' <<<"$row" || fail "PERF-079 does not look for new Image"
grep -Fq 'IntersectionObserver' <<<"$row" || fail "PERF-079 lost the case that is not a defect"
for id in 080 081 082; do
  row=$(grep -F "| PERF-$id |" "$A")
  grep -Fq 'confirmed production host only' <<<"$row" || fail "PERF-$id may probe the clone"
  grep -Fq '`UNMEASURED` ("needs the public URL")' <<<"$row" || fail "PERF-$id lost its clone outcome"
  grep -Fq 'never `PASS` or `N/A`' <<<"$row" || fail "PERF-$id can pass without a measurement"
done

# One section per procedure, up to the next heading.
sec() { awk -v h="$1" '/^### /{on=index($0,h)>0} on' "$P"; }
js=$(sec '(PERF-079)'); srv=$(sec '(PERF-080 to PERF-082)')
[ -n "$js" ] && [ -n "$srv" ] || fail "$P lacks one of the two procedures"
grep -Fq 'desktop and the phone version' <<<"$js" || fail "PERF-079 lost the both-widths case"
grep -Fq "initiatorType" <<<"$js" || fail "PERF-079 lost the browser confirmation"
grep -Fq 'must not flash' <<<"$js" || fail "PERF-079's fix no longer protects the swap"
grep -Fq 'One row each' <<<"$srv" || fail "the three server checks can be folded into one line"
grep -Fq 's-maxage' <<<"$srv" || fail "PERF-081 lost the s-maxage trap"
grep -Fq 'production gate' <<<"$srv" || fail "the server procedure lost the production gate"
grep -Fq 'PERF-080, PERF-081,' "$C" || fail "site-context.md does not name the server checks on a clone"

# The grep the procedure prescribes must find a preload in source and in a minified bundle, and
# must leave vendors out.
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/assets/js/dist" "$T/assets/vendors"
echo "window.addEventListener('load', () => { new Image().src = u; });" > "$T/assets/js/a.js"
echo '(()=>{e.forEach(e=>{(new Image).src=e})})();' > "$T/assets/js/dist/b.js"
echo 'const i=document.createElement("img");i.src=u' > "$T/assets/js/c.js"
echo 'new Image().src = u;' > "$T/assets/vendors/v.js"
echo 'const ImageList = new ImageSet(1);' > "$T/assets/js/no.js"
cmd=$(awk '/^```bash/{on=1;next} /^```/{on=0} on' <<<"$js" | sed "s#<theme-dir>#$T#")
found=$(bash -c "$cmd" | sed -E 's/:.*//; s#.*/##' | sort -u | tr '\n' ' ')
[ "$found" = "a.js b.js c.js " ] || fail "the PERF-079 grep found: $found"

# The reason these rows use must be one the coverage gate accepts.
grep -Fq '"needs the public URL"' skills/wp-audit-run/references/status-vocabulary.md || fail "the allowed reason vanished"

echo PASS
