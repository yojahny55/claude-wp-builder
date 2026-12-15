#!/usr/bin/env bash
# One audit fixed 20 pages, re-read 8 URLs and closed a finding about 106 missing
# descriptions: 30 were still missing. Another listed the image alt check as executed with no
# number, and the report closed a finding about 109 images: 125 had none. A counted finding now
# closes only with a new count over the same set, in full. This runs the report and the coverage
# gate on agent reports of each shape.
set -euo pipefail
. "$(dirname "$0")/../lib/assert.sh"
cd "$(dirname "$0")/../.." || exit 1
grep -Fq 'A count is resolved by a count.' skills/wp-audit-run/references/ledger.md || fail "ledger.md lost the counted-check rule"
grep -Fq 'A partial fix closes a part.' skills/wp-audit-run/references/ledger.md || fail "ledger.md lost the partial-fix rule"
grep -Fq 'the bare id marks every URL' skills/wp-audit-run/references/fix-verification.md || fail "fix-verification.md lost the partial --mark-fixed rule"
grep -Fq '### Counted checks' skills/wp-audit-standards/SKILL.md || fail "the report contract lost measurements"
command -v node >/dev/null || { echo "PASS (SKIP: no node)"; exit 0; }
root=$PWD tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cat >"$tmp/t.mjs" <<'EOF'
import { execFileSync, spawnSync } from 'node:child_process';
import { mkdirSync, writeFileSync, readFileSync, rmSync } from 'node:fs';
const [root, tmp] = process.argv.slice(2);
const bad = (m) => { console.log(`FAIL: ${m}`); process.exit(1); };
const row = (check, population, total, measured, failing, missed = []) => ({ check, population, total, measured, failing, missed });
const finding = (check, resource, population, total, failing) => ({ check, status: 'FAIL', severity: 'WARNING', ownership: 'content', resource,
  message: `${check} on ${resource}`, evidence: 'x', root_cause: check, count: { failing, total, population } });
const alt = (n) => finding('SEO-031', 'site', 'media-library', 214, n);
const desc = (path, n) => finding('SEO-023', `page:${path}`, 'sitemap', 100, n);
// Two audits in a fresh directory; returns the sidecar of the second.
function audits(first, second) {
  rmSync(`${tmp}/w`, { recursive: true, force: true });
  let last;
  [first, second].forEach((report, i) => {
    const day = `2026-10-0${i + 1}`;
    mkdirSync(`${tmp}/w/a${i}`, { recursive: true });
    writeFileSync(`${tmp}/w/a${i}/wp-audit-seo.json`, JSON.stringify({ category: 'seo', ...report }));
    writeFileSync(`${tmp}/w/run${i}.json`, JSON.stringify({ site: 'demo', date: day, categories: ['seo'], findings: [] }));
    const r = spawnSync('node', [`${root}/bin/audit-report.mjs`, '--run', `${tmp}/w/run${i}.json`, '--agents', `${tmp}/w/a${i}`, '--out', `${tmp}/w/out`,
      '--ledger', `${tmp}/w/ledger.json`], { encoding: 'utf8', cwd: `${tmp}/w` });
    if (r.status !== 0) bad(`the report exited ${r.status}: ${r.stderr}`);
    last = JSON.parse(readFileSync(`${tmp}/w/out/informe-${day}.json`, 'utf8'));
  });
  return last;
}
const kept = (side, check, resource) => side.findings.some((f) => f.check === check && f.not_remeasured && (f.resource === resource
  || (f.also_affects || []).some((a) => a.resource === resource)));
const first = { checks_executed: ['SEO-031'], findings: [alt(109)], measurements: [row('SEO-031', 'media-library', 214, 214, 109)] };

let s = audits(first, { checks_executed: ['SEO-031'], findings: [] });
if (!kept(s, 'SEO-031', 'site')) bad('a check listed as executed with no count closed the finding');
if (!s.unmeasured.some((u) => u.check === 'SEO-031')) bad('a check with no count is not reported as unmeasured');
s = audits(first, { checks_executed: ['SEO-031'], findings: [], measurements: [row('SEO-031', 'theme-images', 9, 9, 0)] });
if (!kept(s, 'SEO-031', 'site')) bad('a count over another set closed the finding');
s = audits(first, { checks_executed: ['SEO-031'], findings: [], measurements: [row('SEO-031', 'media-library', 214, 50, 0)] });
if (!kept(s, 'SEO-031', 'site')) bad('a count over part of the set closed the finding');
s = audits(first, { checks_executed: ['SEO-031'], findings: [], measurements: [row('SEO-031', 'media-library', 214, 214, 0)] });
if (s.findings.length) bad('a full clean count did not close the finding');

// Pages: /a/ and /b/ fail. The second run reads /a/ clean and never reads /b/.
const pages = { checks_executed: ['SEO-023'], findings: [desc('/a/', 2), desc('/b/', 2)], measurements: [row('SEO-023', 'sitemap', 100, 100, 2)] };
s = audits(pages, { checks_executed: ['SEO-023'], findings: [], measurements: [row('SEO-023', 'sitemap', 100, 99, 0, ['page:/b/'])] });
if (!kept(s, 'SEO-023', 'page:/b/')) bad('a URL the run did not read was closed with the one it did');
// A child sitemap that did not answer may list any page: none of them can be closed.
s = audits(pages, { checks_executed: ['SEO-023'], findings: [], measurements: [row('SEO-023', 'sitemap', 99, 98, 0, ['sitemap:/type-sitemap.xml'])] });
if (!kept(s, 'SEO-023', 'page:/a/')) bad('a page was closed while a child sitemap was unread');
// A partial fix: /a/ is fixed, /b/ is found again.
s = audits(pages, { checks_executed: ['SEO-023'], findings: [desc('/b/', 1)], measurements: [row('SEO-023', 'sitemap', 100, 100, 1)] });
if (s.findings.length !== 1 || s.findings[0].resource !== 'page:/b/' || s.findings[0].not_remeasured) bad('a partial fix did not leave exactly the unfixed URL open');
if (s.measurements?.[0]?.failing !== 1) bad('the sidecar lost the measurements a re-render compares with');

// Step 6.8 sees the silent check as missing, and a count that contradicts the findings is refused.
const cov = (report) => {
  writeFileSync(`${tmp}/c.json`, JSON.stringify({ category: 'seo', ...report }));
  return spawnSync('node', [`${root}/bin/audit-coverage.mjs`, '--results', `${tmp}/c.json`, '--json'], { encoding: 'utf8' });
};
if (!cov({ checks_executed: ['SEO-031'], findings: [] }).stdout.includes('without a count')) bad('the coverage gate counts a check with no number as executed');
const lie = cov({ checks_executed: ['SEO-031'], findings: [], measurements: [row('SEO-031', 'media-library', 214, 214, 109)] });
if (!/counts 109 failing but the report has no finding/.test(lie.stdout + lie.stderr)) bad('a failing count with no finding was accepted');
EOF
node "$tmp/t.mjs" "$root" "$tmp" || exit 1
echo PASS
