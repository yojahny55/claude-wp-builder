#!/usr/bin/env bash
# Findings with design_impact: true must be approved before they are applied. The page that
# asks was built by hand three times and corrected each time: no before/after pictures, no
# choices inside the page, no way to copy the answers; the pasted text was then parsed by eye.
# bin/decision-sheet.mjs builds the page and parses the answers. This check runs --parse
# (no browser) and, when a Chromium is available, renders a card from a local fixture and
# asserts the injected "after" out-specifies the existing rule.
set -euo pipefail
. "$(dirname "$0")/../lib/assert.sh"
cd "$(dirname "$0")/../.." || exit 1
tool=bin/decision-sheet.mjs
[ -f "$tool" ] || fail "$tool is missing"

fix=skills/wp-audit-run/references/fix.md
grep -Fq 'bin/decision-sheet.mjs' "$fix" || fail "$fix does not point at the decision sheet"
flat=$(tr '\n' ' ' < "$fix" | sed 's/  */ /g')
for needle in '--parse' 'Never apply a `visual` finding without an answer' '`accepted`'; do
  printf '%s' "$flat" | grep >/dev/null -Fc -- "$needle" || fail "$fix lost: $needle"
done
grep -Fq 'decision-sheet.mjs' README.md || fail "README bin table has no decision-sheet.mjs row"
grep -Fq 'decision-sheet.mjs' CLAUDE.md || fail "CLAUDE.md bin list has no decision-sheet.mjs"

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export PATH="${PATH}"

# --- parse: tolerant of chatter around the block, last answer wins, reject => ledger accepted
cat > "$tmp/ans.txt" <<'TXT'
Here you go:
> DECISIONS v1
> DECISION A11Y-001: approve
DECISION a11y.002: reject | brand colour, keep it
DECISION UX_3: other | make it 4.6 not 4.5
DECISION UX_4: pending
DECISION A11Y-001: postpone | later
DECISION X-9: warm | picked the second shade
END DECISIONS
DECISION ignored-after-block: approve
TXT
out=$(node "$tool" --parse "$tmp/ans.txt") || fail "--parse exited non-zero on a valid block"
chk() { printf '%s' "$out" | node -e '
const j=JSON.parse(require("fs").readFileSync(0,"utf8")), d=Object.fromEntries(j.decisions.map(x=>[x.id,x]));
const bad=[];
if(j.decisions.length!==5)bad.push("count "+j.decisions.length);
if(d["A11Y-001"].status!=="postponed"||d["A11Y-001"].note!=="later")bad.push("last answer");
if(d["a11y.002"].status!=="rejected"||d["a11y.002"].ledger!=="accepted"||d["a11y.002"].note!=="brand colour, keep it")bad.push("reject");
if(d["UX_3"].status!=="other"||!d["UX_3"].note)bad.push("other");
if(d["UX_4"].status!=="pending")bad.push("pending");
if(d["X-9"].status!=="chosen"||d["X-9"].option!=="warm")bad.push("custom option");
if(d["ignored-after-block"])bad.push("line after END counted");
if(!j.warnings.some(w=>/A11Y-001.*more than once/.test(w)))bad.push("no duplicate warning");
if(bad.length){console.log(bad.join(", "));process.exit(1);}'; }
r=$(chk) || fail "--parse result wrong: $r"
printf 'DECISION A: other\n' | node "$tool" --parse - | grep >/dev/null -Fc 'has no note' || fail "empty other note was not warned"
echo 'nothing here' | node "$tool" --parse - >/dev/null 2>&1 && fail "--parse of text with no DECISION exited 0"


# a line that starts with DECISION but does not match is warned about and fails the parse
printf 'DECISIONS v1\nDECISION a: approve looks fine\nDECISION b: approve\nEND DECISIONS\n' > "$tmp/bad.txt"
rc=0; node "$tool" --parse "$tmp/bad.txt" >"$tmp/bad.out" 2>"$tmp/bad.err" || rc=$?
[ "$rc" = 1 ] || fail "a dropped DECISION line exited $rc, not 1"
grep >/dev/null -Fc 'line not understood' "$tmp/bad.err" || fail "a dropped DECISION line was not warned about on stderr"
grep >/dev/null -Fc '"id": "b"' "$tmp/bad.out" || fail "the good line was not still parsed"
# --against: an id with no card, or an option the card does not offer, is dropped
echo '{"proposals":[{"id":"A","options":[{"key":"approve"},{"key":"reject"}]}]}' > "$tmp/against.json"
printf 'DECISIONS v1\nDECISION A: approve | ok\nDECISION A2: approve\nEND DECISIONS\n' | node "$tool" --parse - --against "$tmp/against.json" >/dev/null 2>"$tmp/ag.err" && fail "--against accepted an id with no card"
grep >/dev/null -Fc 'no such card' "$tmp/ag.err" || fail "--against did not warn about the unknown id"
printf 'DECISIONS v1\nDECISION A: nope | x\nEND DECISIONS\n' | node "$tool" --parse - --against "$tmp/against.json" >/dev/null 2>&1 && fail "--against accepted an option the card does not offer"
printf 'DECISIONS v1\nDECISION A: reject | x\nEND DECISIONS\n' | node "$tool" --parse - --against "$tmp/against.json" >/dev/null 2>&1 || fail "--against refused a valid answer"

# --- escaping and sidecar ids: no browser needed (no page/selector => card without pictures)
cat > "$tmp/esc.json" <<'JSON'
[{"id":"E-1","title":"<img src=x onerror=1>\"&","why":"</textarea><script>alert(1)</script>",
  "options":[{"key":"approve","label":"</textarea><b>x</b>","recommended":true}]}]
JSON
cat > "$tmp/sc.json" <<'JSON'
{"findings":[{"check":"A","design_impact":true,"page":"/x"},{"check":"A","design_impact":true,"page":"/y"},{"design_impact":true},{"check":"Z","design_impact":false}]}
JSON
mkdir -p "$tmp/e1" "$tmp/e2"
node "$tool" build --out "$tmp/e1" --proposals "$tmp/esc.json" --date 2026-01-02 >/dev/null 2>&1 || true
eh="$tmp/e1/decisions-2026-01-02.html"; [ -f "$eh" ] || fail "page with no browser-needing card was not written"
grep -Fq '&lt;img src=x' "$eh" || fail "title was not escaped"
grep -Fq '<img src=x' "$eh" && fail "raw title markup reached the page"
grep -Fq '<script>alert' "$eh" && fail "raw script from a proposal reached the page"
node "$tool" build --out "$tmp/e2" --sidecar "$tmp/sc.json" --date 2026-01-02 >/dev/null 2>&1 || true
ids=$(grep -o 'data-id="[^"]*"' "$tmp/e2/decisions-2026-01-02.html" | tr '\n' ' ') || true
[ "$ids" = 'data-id="A" data-id="A-2" data-id="finding-3" ' ] || fail "sidecar findings did not get unique ids: $ids"

# the same check on another page is another card, even when a proposal covers the first page
echo '[{"id":"P1","title":"t","check":"A","page":"/x"}]' > "$tmp/pp.json"
echo '{"findings":[{"check":"A","design_impact":true,"page":"/x"},{"check":"A","design_impact":true,"page":"/y"}]}' > "$tmp/sc2.json"
mkdir -p "$tmp/e3"
node "$tool" build --out "$tmp/e3" --proposals "$tmp/pp.json" --sidecar "$tmp/sc2.json" --date 2026-01-02 >/dev/null 2>&1 || true
ids=$(grep -o 'data-id="[^"]*"' "$tmp/e3/decisions-2026-01-02.html" | tr '\n' ' ') || true
[ "$ids" = 'data-id="P1" data-id="A" ' ] || fail "a second page with the same check got no card: $ids"
# a site-wide finding (no page) is covered by the proposal of its check, page or not
echo '{"findings":[{"check":"A","design_impact":true}]}' > "$tmp/sc3.json"
mkdir -p "$tmp/e4"
node "$tool" build --out "$tmp/e4" --proposals "$tmp/pp.json" --sidecar "$tmp/sc3.json" --date 2026-01-02 >/dev/null 2>&1 || true
ids=$(grep -o 'data-id="[^"]*"' "$tmp/e4/decisions-2026-01-02.html" | tr '\n' ' ') || true
[ "$ids" = 'data-id="P1" ' ] || fail "a site-wide finding got a duplicate card beside its proposal: $ids"
# ...but listed before the page's own finding it does not take that page's proposal
echo '{"findings":[{"check":"A","design_impact":true},{"check":"A","design_impact":true,"page":"/x"}]}' > "$tmp/sc4.json"
mkdir -p "$tmp/e5"
node "$tool" build --out "$tmp/e5" --proposals "$tmp/pp.json" --sidecar "$tmp/sc4.json" --date 2026-01-02 >/dev/null 2>&1 || true
ids=$(grep -o 'data-id="[^"]*"' "$tmp/e5/decisions-2026-01-02.html" | tr '\n' ' ') || true
[ "$ids" = 'data-id="P1" data-id="A" ' ] || fail "card coverage depends on sidecar order: $ids"
node -e 'const j=JSON.parse(require("fs").readFileSync(process.argv[1]));const a=j.proposals.find(p=>p.id==="A");if(!a||a.page)process.exit(1)' "$tmp/e5/decisions-2026-01-02.json" \
  || fail "the page's finding lost its proposal to the site-wide one listed first"
# prose starting with DECISION above a valid block is not a dropped answer
printf 'DECISION needed here\nDECISIONS v1\nDECISION A: approve | ok\nEND DECISIONS\n' | node "$tool" --parse - >/dev/null 2>&1 \
  || fail "prose above a valid block failed the parse"
# ...nor an answer when it happens to fit the grammar
out=$(printf 'DECISION needed: soon\nDECISIONS v1\nDECISION A: approve | ok\nEND DECISIONS\n' | node "$tool" --parse - --against "$tmp/against.json" 2>/dev/null) \
  || fail "grammatical prose above a valid block failed the parse"
grep >/dev/null -c '"needed"' <<<"$out" && fail "prose above the block was read as an answer: $out"
printf 'DECISION A: approve\nDECISION B approve\n' | node "$tool" --parse - >/dev/null 2>&1 && fail "a malformed line with no block was not reported"
# --against or --proposals that parse but are not objects are usage errors (2), not crashes
echo null > "$tmp/null.json"
rc=0; printf 'DECISIONS v1\nDECISION A: approve\nEND DECISIONS\n' | node "$tool" --parse - --against "$tmp/null.json" >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "--against null exited $rc, not 2"
rc=0; node "$tool" build --out "$tmp/e4" --proposals "$tmp/null.json" --date 2026-01-02 >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "--proposals null exited $rc, not 2"
echo '[null]' > "$tmp/nulls.json"
rc=0; node "$tool" build --out "$tmp/e4" --proposals "$tmp/nulls.json" --date 2026-01-02 >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "--proposals [null] exited $rc, not 2"
# --date becomes part of a file name: no path traversal
for d in 'a/../../zz' '../x' 'a b'; do
  rc=0; node "$tool" build --out "$tmp/e3" --proposals "$tmp/pp.json" --date "$d" >/dev/null 2>&1 || rc=$?
  [ "$rc" = 2 ] || fail "--date '$d' exited $rc, not 2"
done
[ ! -e "$tmp/zz.html" ] && [ ! -e "$tmp/zz.json" ] || fail "--date escaped --out"

# --- build needs a browser
core=${PLAYWRIGHT_CORE:-}
if [ -z "$core" ] || [ ! -d "$core" ]; then
  [ "${CHECKS_REQUIRE_BROWSER:-0}" = 1 ] && fail "CHECKS_REQUIRE_BROWSER=1 and PLAYWRIGHT_CORE is not set to a directory"
  echo "SKIP: no PLAYWRIGHT_CORE, the render half of decision-sheet did not run"; echo "PASS (parse + docs half)"; exit 0
fi
cat > "$tmp/p.html" <<'HTML'
<!doctype html><title>t</title><style>.cta{color:#999;background:#fff;font-size:16px;padding:8px 16px;display:inline-block;transition:color 2s}
body .wrap .cta{color:#888}</style><body><div class="wrap"><a class="cta" href="#">Subscribe</a></div>
HTML
cat > "$tmp/prop.json" <<JSON
[{"id":"A11Y-001","title":"Low contrast CTA","page":"file://$tmp/p.html","selector":".cta","css":".cta{color:#595959}",
  "measured":{"before":{"ratio":"2.8"},"after":{"ratio":"7.0"}},
  "options":[{"key":"approve","label":"Approve","recommended":true},{"key":"reject","label":"Keep"}]},
 {"id":"UX-2","title":"Missing target","page":"file://$tmp/p.html","selector":".nope","css":".x{color:red}"}]
JSON
mkdir -p "$tmp/res"
rc=0; node "$tool" build --out "$tmp/res" --proposals "$tmp/prop.json" --date 2026-01-02 >"$tmp/build.out" 2>"$tmp/build.err" || rc=$?
if [ "$rc" = 2 ] && grep -Fq 'no existing Chromium' "$tmp/build.err"; then
  [ "${CHECKS_REQUIRE_BROWSER:-0}" = 1 ] && fail "CHECKS_REQUIRE_BROWSER=1 and there is no Chromium"
  echo "SKIP: no Chromium, the render half did not run"; echo "PASS (parse, escaping, docs)"; exit 0
fi
[ "$rc" = 3 ] || fail "a card with a missing selector must exit 3 (incomplete), got $rc: $(tail -3 "$tmp/build.err")"
html="$tmp/res/decisions-2026-01-02.html"
[ -f "$html" ] && [ -f "${html%.html}.json" ] || fail "page or json not written to --out"
grep -Fq 'data:image/jpeg;base64,' "$html" || fail "no embedded picture"
grep -Fq 'Recommended' "$html" || fail "no recommended badge"
grep -Fq 'type="radio"' "$html" || fail "no radio options"
grep -Fq 'navigator.clipboard' "$html" && grep -Fq "execCommand('copy')" "$html" || fail "copy has no clipboard + fallback"
grep -Fq 'Not measured' "$html" || fail "the missing selector was not flagged as not measured"
# the injected rule beat the higher-specificity existing one, and the transition did not hide it
node -e '
const j=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"));
const m=j.proposals[0].measured;
if(m.length!==2)throw new Error("viewports "+m.length);
for(const v of m){ if(v.before.values.color!=="rgb(136, 136, 136)"||v.after.values.color!=="rgb(89, 89, 89)")throw new Error(v.viewport+" "+JSON.stringify(v.before.values)+JSON.stringify(v.after.values)); }
' "${html%.html}.json" || fail "after value not applied over the existing rule (specificity or transition)"
echo "PASS"
