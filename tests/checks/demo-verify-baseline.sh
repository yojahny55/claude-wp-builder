#!/usr/bin/env bash
# demo-verify exits 1 on any blocking finding, so on a site with old defects it exits 1 before a
# change and after it, and says nothing about the change. --baseline <findings.json> fails only on
# findings that are not in an earlier walk. The comparison is checked without a browser; the tool
# refuses a baseline it cannot compare, and the one it is about to overwrite, before starting one;
# and a real walk passes against itself and fails when one finding is missing from the baseline.
# A new demo owes nothing, so the commands that gate one may never pass the flag.
set -euo pipefail
. "$(dirname "$0")/../lib/assert.sh"
cd "$(dirname "$0")/../.." || exit 1

tool=bin/demo-verify.mjs
lib=bin/lib/findings-baseline.mjs
walk=skills/wp-demo-verify-run/references/walk.md

need_token "$walk" 'Never pass it for a page `/wp-demo` or `/wp-yolo` built' "$walk lets a new build carry old defects"
need_token "$walk" 'only when the user asks' "$walk lets the run choose a baseline on its own"
need_token "$walk" 'never as a clean run' "$walk lets known findings read as clean"
need_token docs/commands.md '--baseline <findings.json>' "docs/commands.md does not document --baseline"
for f in commands/wp-demo.md commands/wp-yolo.md commands/wp-finalize.md skills/wp-demo-run skills/wp-yolo-run skills/wp-finalize-run skills/wp-demo-craft; do
  if [ "$(grep -rhE -- 'demo-verify.*--baseline|--baseline.*demo-verify' "$f" | wc -l)" -gt 0 ]; then fail "$f passes --baseline: a gate on a new build must see every finding"; fi
done

require_tool node

# --- the comparison ----------------------------------------------------------------------------
node --input-type=module - <<'JS' || fail "$lib compares wrong (above)"
import { baselineProblem, compareToBaseline, forPrint, mergeBoxes, pageKey, pageKeys } from './bin/lib/findings-baseline.mjs';
let bad = 0;
const eq = (what, got, want) => { const [g, w] = [got, want].map((x) => JSON.stringify(x)); if (g !== w) { bad++; console.log(`${what}: got ${g}, want ${w}`); } };
const run = { widths: '1440x900', positions: 6, motion: true, gaps: true };
const rep = (findings, url = 'http://127.0.0.1:1000/a.html', extra = {}) => ({ run, pages: [{ url, findings: structuredClone(findings), ...extra }] });
const cmp = (a, b, extra) => { const c = compareToBaseline(rep(a), rep(b, 'http://127.0.0.1:2000/a.html', extra)); return [c.fresh, c.known, c.fixed.length]; };
const over = (...sel) => ({ kind: 'overflow', pass: 'normal', width: 390, section: 'hero', y: 10, culprits: sel.slice(0, 5).map((s) => ({ selector: s, right: 500 })), boxes: sel });
const gap = (overflow, ...sel) => ({ ...over(...sel), kind: 'breakpoint-gap', width: 767, overflow });
const dead = { kind: 'dead-scroll', pass: 'normal', width: 1440, section: 'hero', nth: 1, y: 40 };
const clip = { kind: 'clipped-copy', pass: 'normal', width: 390, section: 'faq', text: 'Hello', index: 7 };
const cue = { kind: 'cue-never-peaks', pass: 'normal', width: 1440, text: 'Hi', max: 0.4 };

eq('page key drops the origin', pageKey('http://127.0.0.1:4/x/?p=2'), '/x/?p=2');
eq('same walk', cmp([dead, clip, cue], [dead, clip, cue]), [0, 3, 0]);
eq('moved, not new', cmp([dead, cue], [{ ...dead, y: 900 }, { ...cue, max: 0.5 }]), [0, 2, 0]);
eq('more positions of one section', cmp([dead], [dead, { ...dead, y: 80 }]), [0, 2, 0]);
eq('another section', cmp([dead], [dead, { ...dead, section: 'faq' }]), [1, 1, 0]);
eq('another section of the same class', cmp([dead], [dead, { ...dead, nth: 2 }]), [1, 1, 0]);
eq('another width', cmp([dead], [{ ...dead, width: 390 }]), [1, 0, 1]);
eq('reduced pass is its own', cmp([dead], [dead, { ...dead, pass: 'reduced' }]), [1, 1, 0]);
eq('other clipped text', cmp([clip], [{ ...clip, text: 'Bye' }]), [1, 0, 1]);
eq('old clipped text seen from an added section', cmp([clip], [clip, { ...clip, section: 'promo' }]), [0, 2, 0]);
eq('its element moved', cmp([clip], [{ ...clip, index: 9 }]), [0, 1, 0]);
eq('a second element with that text', cmp([clip], [clip, { ...clip, index: 9 }]), [1, 1, 0]);
eq('a second cue with that text', cmp([cue], [cue, cue]), [1, 1, 0]);
eq('fixed', cmp([dead, clip], [clip]), [0, 1, 1]);
eq('one box of three fixed', cmp([over('a', 'b', 'c')], [over('a', 'c')]), [0, 1, 1]);
eq('a box added', cmp([over('a')], [over('a', 'z')]), [1, 0, 0]);
eq('a sixth box, not among the five shown', cmp([over('a', 'b', 'c', 'd', 'e')], [over('a', 'b', 'c', 'd', 'e', 'f')]), [1, 0, 0]);
eq('one more box of the same name', cmp([over('div')], [over('div', 'div')]), [1, 0, 0]);
eq('overflow with no box', pageKeys([over()])[0].keys, ['overflow normal 390px']);
eq('a gap that starts to overflow', cmp([gap(false, 'x')], [gap(900, 'x')]), [1, 0, 0]);
eq('gaps not measured are not fixed', [cmp([gap(false, 'x')], [], { gapsUnmeasured: true }), cmp([gap(false, 'x')], [], { gapsUnmeasured: [767] }), cmp([gap(false, 'x')], [])], [[0, 0, 0], [0, 0, 0], [0, 0, 1]]);
eq('advisory rows never count', cmp([], [{ kind: 'unobserved', pass: 'normal', width: 1440, section: 'x', advisory: true }]), [0, 0, 0]);
const crash = { kind: 'page-crashed', pass: 'normal', width: 0, error: 'x' };
eq('a crash is never known, and fixes nothing', cmp([dead, crash], [crash]), [1, 0, 0]);
const unseen = (old, now, extra) => { const b = rep(old); Object.assign(b.pages[0], extra); const c = compareToBaseline(b, rep(now)); return [c.fresh, c.unseen]; };
eq('a gap the baseline did not measure blocks, and says so', [unseen([], [gap(false, 'x')], { gapsUnmeasured: [767] }), unseen([], [gap(false, 'x')], { gapsUnmeasured: true }), unseen([], [gap(false, 'x')], { gapsUnmeasured: [991] })], [[1, 1], [1, 1], [1, 0]]);
eq('a page that crashed in the baseline', [unseen([crash], [dead]), unseen([crash], [crash])], [[1, 1], [1, 0]]);
const pages = compareToBaseline(rep([dead], 'http://h/old'), rep([dead], 'http://h/new'));
eq('new and missing page', [pages.fresh, pages.newPages, pages.missingPages], [1, ['/new'], ['/old']]);
const marked = rep([dead, clip]); compareToBaseline(rep([dead]), marked);
eq('known rows are marked', marked.pages[0].findings.map((f) => f.known ?? false), [true, false]);
eq('boxes of two positions', mergeBoxes(['a', 'div', 'f'], ['a', 'div', 'div', 'g']), ['a', 'div', 'f', 'div', 'g']);
eq('printed as before', JSON.stringify(clip, forPrint), '{"kind":"clipped-copy","pass":"normal","width":390,"section":"faq","text":"Hello"}');
eq('an engine-delta keeps its element', JSON.stringify({ kind: 'engine-delta', element: 'h2.title' }, forPrint), '{"kind":"engine-delta","element":"h2.title"}');
eq('usable', baselineProblem(rep([dead]), { ...run }), '');
for (const [what, b] of [['not findings', {}], ['null', null], ['no run', { pages: [] }], ['other widths', { ...rep([]), run: { ...run, widths: '390x844' } }], ['other motion', { ...rep([]), run: { ...run, motion: false } }]]) if (!baselineProblem(b, run)) { bad++; console.log(`accepted: ${what}`); }
process.exit(bad ? 1 : 0);
JS

work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
fx=tests/fixtures/overflow-escape/index.html
args=(--positions 3 --widths 1280x800 --no-firefox --no-gaps)
walkit() { rc=0; out=$(node "$tool" "$fx" "${args[@]}" "$@" 2>&1) || rc=$?; }
expect() { [ "$rc" = "$1" ] || fail "exit $rc, want $1 ($2): $out"; case "$out" in *"$2"*) ;; *) fail "did not say: $2 -- $out" ;; esac; }

if ! node "$tool" --probe >/dev/null 2>&1; then
  [ "${CHECKS_REQUIRE_BROWSER:-0}" = 1 ] && fail "CHECKS_REQUIRE_BROWSER=1 and demo-verify --probe finds no browser"
  echo "PASS (static only -- no playwright-core or browser, the walk was NOT exercised)"
  exit 0
fi

walkit --out "$work/a"; expect 1 'blocking finding(s)'
node -e '
  const f = require(process.argv[1]).pages[0].findings; const o = f.find((x) => x.kind === "overflow"); const n = f.find((x) => x.kind === "no-engine");
  if (!o?.boxes?.length || o.boxes.length < o.culprits.length || !(n?.nth >= 1)) { console.log(JSON.stringify([o, n])); process.exit(1); }' "$work/a/findings.json" \
  || fail "the walk no longer records boxes and nth, which tell same-named defects apart"
/bin/cp "$work/a/findings.json" "$work/base.json"

# Refused before a browser starts, so nothing is written.
walkit --out "$work/a" --baseline "$work/a/findings.json"; expect 1 'is the file this walk writes'
cmp -s "$work/a/findings.json" "$work/base.json" || fail "a refused baseline was overwritten"
walkit --out "$work/b" --baseline "$work/none.json"; expect 1 'is unreadable'
walkit --out "$work/b" --baseline "$work/base.json" --no-motion; expect 1 'cannot be compared'
walkit --out "$work/b" --baseline; expect 1 '--baseline needs a value'
[ ! -e "$work/b" ] || fail "a refused baseline still walked"

node -e '
  const fs = require("fs"); const r = JSON.parse(fs.readFileSync(process.argv[1]));
  const i = r.pages[0].findings.findIndex((f) => f.kind === "overflow"); if (i < 0) process.exit(1);
  r.pages[0].findings.splice(i, 1); fs.writeFileSync(process.argv[2], JSON.stringify(r));' "$work/base.json" "$work/less.json" \
  || fail "the fixture no longer overflows"
# Two walks at once: against itself, and against a baseline that lacks one finding.
( walkit --out "$work/c" --baseline "$work/less.json"; expect 1 '1 new blocking finding(s)' ) &
less=$!
walkit --out "$work/b" --baseline "$work/base.json"; expect 0 '0 new blocking finding(s)'
expect 0 '[known]'; expect 0 'known and still there'
wait "$less" || exit 1

echo "PASS: demo-verify --baseline fails on new findings only, and never calls known ones clean"
