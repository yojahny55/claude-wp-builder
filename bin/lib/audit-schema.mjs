// The audit finding schema, the check catalogs and the UNMEASURED reason vocabulary, in one
// place, so that bin/audit-report.mjs (aggregation) and bin/audit-coverage.mjs (Step 6.8)
// read an agent's report the same way.
//
// Why a module and not prose alone: seven agents each drifted into their own key names
// (`code` for `check`, `owner` for `ownership`, `fix: "auto"` for `auto_fixable`), and the
// parent wrote a throwaway script per run to map them back. The canonical schema is
// skills/wp-audit-standards/SKILL.md ("Report contract"); the alias table below is the only
// place the drift is tolerated, and it is listed there too.

import { readFileSync, readdirSync, statSync, existsSync } from 'node:fs';
import { basename, dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

export const PLUGIN_ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');

export const SEVERITIES = ['CRITICAL', 'WARNING', 'INFO'];
export const OWNERSHIPS = ['code', 'setting', 'content', 'manual'];
export const STATUSES = ['PASS', 'FAIL', 'UNMEASURED', 'N/A'];

// key a report may carry -> the canonical key. Order matters only when two aliases of one
// key are present: the canonical key always wins, then the first alias listed.
export const KEY_ALIASES = {
  check: ['code', 'id', 'check_id', 'check_code', 'checkId'],
  ownership: ['owner', 'fix_owner', 'fixOwner'],
  message: ['title', 'description', 'summary', 'problem'],
  fix: ['method', 'remediation'],
  evidence: ['proof', 'measurement'],
  root_cause: ['rootCause', 'root-cause', 'cause'],
  design_impact: ['designImpact', 'design-impact'],
  status: ['result', 'outcome'],
  reason: ['why', 'blocker'],
};

const SEVERITY_ALIASES = {
  CRITICAL: 'CRITICAL', ERROR: 'CRITICAL', HIGH: 'CRITICAL', BLOCKER: 'CRITICAL',
  WARNING: 'WARNING', WARN: 'WARNING', MEDIUM: 'WARNING', MAJOR: 'WARNING',
  INFO: 'INFO', INFORMATIONAL: 'INFO', LOW: 'INFO', NOTE: 'INFO', MINOR: 'INFO',
};
const STATUS_ALIASES = {
  PASS: 'PASS', PASSED: 'PASS', OK: 'PASS',
  FAIL: 'FAIL', FAILED: 'FAIL', FINDING: 'FAIL',
  UNMEASURED: 'UNMEASURED', 'NOT MEASURED': 'UNMEASURED', SKIPPED: 'UNMEASURED',
  'N/A': 'N/A', NA: 'N/A', 'NOT APPLICABLE': 'N/A',
};

const EXEMPT_ID = /^(A11Y-AXE|PERF-LH)-/; // browser-suite evidence rows, not catalog criteria
// An id this plugin's catalogs would own; anything else (a suite metric, a custom row) is not
// checked against them.
const CATALOG_SHAPED = /^(SEC|SEO|A11Y|PERF|WP|UX|STORE)-\d+(@\d+)?$|^GEO-[DAUP]\d+(@\d+)?$/;

export const CATALOGS = {
  security: 'agents/wp-audit-security.md',
  seo: 'agents/wp-audit-seo.md',
  a11y: 'agents/wp-audit-a11y.md',
  performance: 'agents/wp-audit-performance.md',
  'best-practices': 'agents/wp-audit-practices.md',
  geo: 'agents/wp-audit-geo.md',
  usability: 'skills/wp-audit-ux-standards/SKILL.md',
  store: 'agents/wp-audit-store.md',
};
// Names agents and run files use for a category -> the catalog key.
const CATEGORY_ALIASES = {
  practices: 'best-practices', 'best practices': 'best-practices', bestpractices: 'best-practices', wp: 'best-practices',
  accessibility: 'a11y', ux: 'usability', perf: 'performance', sec: 'security',
};
export function canonicalCategory(name) {
  if (typeof name !== 'string') return null;
  const key = name.trim().toLowerCase().replace(/^wp-audit-/, '');
  const mapped = CATEGORY_ALIASES[key] ?? key;
  return CATALOGS[mapped] ? mapped : null;
}

const ID_CELL = /^`?((?:SEC|SEO|A11Y|PERF|WP|UX|STORE)-\d+(?:@\d+)?|GEO-[DAUP]\d+(?:@\d+)?)`?$/;

// The ids in a catalog: the first cell of every table row whose first cell is a check id.
// Read from the agent's own file (and, for usability, its standards skill) -- never from a
// copy, because a stored list that drifts reports green coverage for checks nobody ran.
export function readCatalog(category, root = PLUGIN_ROOT) {
  const rel = CATALOGS[category];
  if (!rel) throw new Error(`unknown audit category: ${category}`);
  const path = join(root, rel);
  const ids = [];
  for (const line of readFileSync(path, 'utf8').split('\n')) {
    if (!line.startsWith('|')) continue;
    const cell = line.split('|')[1]?.trim() ?? '';
    const m = ID_CELL.exec(cell);
    if (m && !ids.includes(m[1])) ids.push(m[1]);
  }
  return ids;
}

// Reasons that keep an UNMEASURED check out of the "missing" list (Step 6.8, point 2).
// Anything else -- "not measured in this run", "not run", "no browser measurement", "clone",
// an empty reason -- is measurable with tools already present and counts as missing.
export const ALLOWED_UNMEASURED = [
  { key: 'credentials', re: /credential|password|log-?in|api[ -]?key|token|authenticat|secret/i },
  { key: 'network', re: /network|third[- ]party|external (service|api|tool)|rate[- ]limit|quota|offline|dns/i },
  { key: 'production', re: /production|public url|prod[- ]gate|gate busy|host (is )?blocked|waf|live host/i },
  // A report-only run writes nothing, and a few checks are a write: the store audit's Store API
  // cart opens a session. The reason has to name the run and the write, not just the mode.
  { key: 'report-only', re: /report-only run\b.*\b(write|session)/i },
  { key: 'tier', re: /needs? (a )?tier|tier [123] (is |was )?(not |un)?(available|run|reachable)|no tier [123]|tier [123] never ran|no wp-cli|no (browser tool and no suite)|no node/i },
];
export function classifyUnmeasured(reason) {
  if (typeof reason !== 'string' || !reason.trim()) return null;
  for (const { key, re } of ALLOWED_UNMEASURED) if (re.test(reason)) return key;
  return null;
}

// Checks whose result is a count over a set of pages or images. Their value is the count: "it
// ran" says nothing on its own. In one audit the image check was listed as executed with no
// number and the finding, 109 of 214 images, was closed; 125 were missing. In another, 8 URLs
// were re-read and a finding about 106 was closed; 30 were still missing.
export const COUNTED_CHECKS = new Set(['SEO-023', 'SEO-031', 'SEO-035', 'SEO-036', 'SEO-037', 'SEO-070', 'SEO-071', 'SEO-072', 'SEO-073']);
export const NO_COUNT_REASON = 'listed as executed without a count (no "measurements" row)';

// One row of a report's `measurements`: { check, population, total, measured, failing, missed[] }.
export function measurementProblem(row) {
  if (!row || typeof row !== 'object' || typeof row.check !== 'string') return 'is not an object with a "check"';
  if (typeof row.population !== 'string' || !row.population.trim()) return `${row.check} has no "population" (what was counted: sitemap, media-library...)`;
  for (const key of ['total', 'measured', 'failing']) {
    if (!Number.isInteger(row[key]) || row[key] < 0) return `${row.check} "${key}" must be a whole number`;
  }
  if (row.measured > row.total || row.failing > row.measured) return `${row.check} must have failing <= measured <= total`;
  if (row.missed !== undefined && !Array.isArray(row.missed)) return `${row.check} "missed" must be an array of resources`;
  return null;
}

// One spelling per page: `page:/x`, with the front page as `page:/`. Reports and ledgers written
// before the suite filed pages by path hold its labels: `page:x/`, `page:home` for the front page
// (`page:home/` is the page /home/), and `page:8 paginas` or `page:_sitio-g2` for the whole site.
export function pageResource(resource) {
  const page = /^page:(.*)$/s.exec(String(resource ?? '').trim())?.[1];
  if (page === undefined) return null;
  if (/^https?:/i.test(page)) return `page:${page.replace(/\/+$/, '')}`;
  if (/^(\d+ paginas|_sitio.*)$/.test(page)) return 'site';
  if (/^(home)?$/i.test(page)) return 'page:/';
  return `page:/${page.replace(/^\/+|\/+$/g, '')}`;
}

// The suite's criteria that are answered once for the whole site (`SITIO` and the Lighthouse
// summaries in templates/audit-suite/lib/plan.js; tests/checks/audit-page-identity.sh compares the
// two). One that failed on a single page used to be filed under that page.
const SITE_LEVEL = /^(UX-0(29|32|34|36|38|40|51|52|55|56)|PERF-LH-41-[4-7])$/;
export const siteLevelCheck = (check) => SITE_LEVEL.test(check);

// Whether this run's measurements can say that a counted finding is gone. Any other check
// answers true: its own rules decide.
export function countedAgain(finding, measurements) {
  if (!COUNTED_CHECKS.has(finding.check)) return true;
  const row = (measurements || []).find((m) => m.check === finding.check);
  if (!row) return false;
  if (finding.count?.population && finding.count.population !== row.population) return false;
  // An entry from before counts carried a population does not say what it counted. A clean count
  // answers for it; one that still fails may be about another set, so it closes nothing but a page.
  if (!finding.count?.population && row.failing > 0 && !/^page:/.test(finding.resource || '')) return false;
  if (row.measured >= row.total) return true;
  // Part of the set was read. One page can still be answered for, when the row names the pages
  // it missed and this is not one of them; a site-wide count cannot. An unread child sitemap
  // (`sitemap:...`) hides pages nobody can name, so it keeps every page open.
  const page = pageResource(finding.resource);
  return /^page:/.test(page || '') && Boolean(row.missed?.length)
    && row.missed.every((m) => /^page:/.test(m))
    && row.missed.length >= row.total - row.measured && !row.missed.some((m) => pageResource(m) === page);
}

// The day each catalog id entered its catalog; `origin` holds the ids that were there before the
// ledger existed. Agents used to file findings under codes no catalog had, and the catalogs later
// gave some of those codes to other checks: `SEC-048` was one site's database snippets before it
// was the consent check, and the first run of the consent check closed the snippets.
// tests/checks/audit-ledger-coverage.sh fails when a catalog id is missing from the file.
const CHECK_SINCE = new Map(Object.entries(JSON.parse(readFileSync(join(PLUGIN_ROOT, 'bin/lib/check-since.json'), 'utf8')))
  .flatMap(([day, ids]) => (day === 'origin' ? [] : ids.map((id) => [id, day]))));

// Whether something recorded on `seen` (an ISO date) under `check` is older than the check
// itself, so it names another defect and this check can neither find it nor close it.
export function predatesCheck(check, seen) {
  const since = CHECK_SINCE.get(check);
  return Boolean(since) && typeof seen === 'string' && /^\d{4}-\d{2}-\d{2}/.test(seen) && seen.slice(0, 10) < since;
}

// A path as `paths_covered` and a resource both spell it: relative to the site root, from
// `wp-content/` on when it has one or starts just below it (`plugins/<slug>/x.php`), with no
// trailing slash, wildcard or line number.
const FILE_SUFFIX = /(\.(?:php|css|scss|js|mjs|jsx|ts|twig))[:#].*$/i; // `x.php:12`, `x.php:prefix_init`
function sitePath(value, siteRoot) {
  let path = String(value).trim().replace(/^(file|dir|path):/i, '').replace(FILE_SUFFIX, '$1').replace(/:[\d,-]+$/, '').replace(/(\/\*+)+$/, '');
  const root = resolve(siteRoot || '.');
  if (path === root || path.startsWith(`${root}/`)) path = path.slice(root.length + 1);
  const content = path.search(/(^|\/)wp-content(\/|$)/);
  if (content > -1) path = path.slice(content).replace(/^\//, '');
  return path.replace(/^\.(\/|$)/, '').replace(/^(plugins|mu-plugins|themes)(?=\/|$)/, 'wp-content/$1').replace(/\/+$/, '');
}

// The theme and plugin files a resource names. Root files (`wp-config.php`), uploads, options,
// routes and URLs are not here: no agent is given a share of them, so paths do not decide them.
const CODE_TREE = /(^|\/)(plugins|mu-plugins|themes)\/[^/]/;
const THEME_FILE = /^(?!wp-|xmlrpc\.php)[\w@][\w@./-]*\.(php|css|scss|js|mjs|jsx|ts|twig)$/i;
function codeFiles(resource, siteRoot) {
  return String(resource ?? '').split(/[\s;,]+/)
    .filter((token) => token && !/^[a-z]+:\/\//i.test(token))
    .map((token) => sitePath(token, siteRoot))
    .filter((path) => CODE_TREE.test(path) || THEME_FILE.test(path));
}

// Whether every theme or plugin file `resource` names is inside `paths`, the ones the reports
// that ran its check declare in `paths_covered`. Null means no report limited itself.
export function pathsRead(resource, paths, siteRoot) {
  if (!paths) return true;
  const declared = paths.map((path) => (/^\/(?!.*wp-content)/.test(path) && resolve(path) !== resolve(siteRoot || '.') ? null : sitePath(path, siteRoot)))
    .filter((path) => path !== null);
  const inside = (path) => declared.some((dir) => dir === '' || path === dir || path.startsWith(`${dir}/`));
  return codeFiles(resource, siteRoot).every((path) => inside(path) || (!CODE_TREE.test(path) && themeFileRead(path, declared, siteRoot)));
}

// `inc/hooks.php:12` does not say which theme it is in, so the disk decides, and only with proof:
// every theme of the declared family (child and parent) that has the file must be declared. A path
// only a theme outside the family has was not read, and one only a plugin has is that plugin's, a
// loose file (`plugins/hello.php`) included. One may also start at the plugin or theme folder
// (`<slug>/includes/x.php`), and then that folder decides. One nobody has is a deleted theme file
// when its directory is still in a declared theme. With no wp-content under `siteRoot` nothing is
// proved.
function themeFileRead(path, declared, siteRoot) {
  const content = join(siteRoot || '.', 'wp-content');
  const list = (kind) => (existsSync(join(content, kind)) ? readdirSync(join(content, kind)) : []);
  const has = (kind, name, file) => existsSync(join(content, kind, name, file));
  const isDeclared = (kind, name) => declared.some((dir) => dir === '' || dir === 'wp-content' || dir === `wp-content/${kind}` || dir === `wp-content/${kind}/${name}`);
  const parentOf = (name) => {
    if (!has('themes', name, 'style.css')) return null;
    return /^[ \t/*#@]*Template:[ \t]*(\S+)/mi.exec(readFileSync(join(content, 'themes', name, 'style.css'), 'utf8').slice(0, 8192))?.[1] ?? null;
  };
  const themes = list('themes');
  const read = themes.filter((name) => isDeclared('themes', name));
  const family = themes.filter((name) => read.includes(name) || read.includes(parentOf(name)) || read.some((one) => parentOf(one) === name));
  const owners = family.filter((name) => has('themes', name, path));
  if (owners.length) return owners.every((name) => read.includes(name));
  if (themes.some((name) => has('themes', name, path))) return false;
  const slug = path.split('/')[0];
  const holders = ['plugins', 'mu-plugins', 'themes'].flatMap((kind) => list(kind)
    .filter((name) => has(kind, name, path) || (name === slug && existsSync(join(content, kind, path)))).map((name) => [kind, name]));
  if (holders.length) return holders.every(([kind, name]) => isDeclared(kind, name));
  return read.some((name) => has('themes', name, dirname(path)));
}

function pick(obj, canonical) {
  if (obj[canonical] !== undefined) return obj[canonical];
  for (const alias of KEY_ALIASES[canonical] || []) if (obj[alias] !== undefined) return obj[alias];
  return undefined;
}

// Normalize one entry (a finding, a pass, an UNMEASURED/N-A row) to canonical keys.
// Returns { entry, notes } where notes lists the aliases it had to translate. Does not
// judge validity; validateFinding does.
export function normalizeEntry(raw) {
  const notes = [];
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return { entry: raw, notes };
  const entry = { ...raw };
  // `Fix: auto|manual` (the dispatch line) and `fix: true` mean auto_fixable, not the fix text;
  // convert first so `method` / `remediation` can then supply the text.
  if (entry.fix === true || entry.fix === false || /^(auto|manual)$/i.test(String(entry.fix ?? ''))) {
    if (entry.auto_fixable === undefined) entry.auto_fixable = entry.fix === true || /^auto$/i.test(String(entry.fix));
    notes.push('fix (auto|manual|boolean) -> auto_fixable');
    delete entry.fix;
  }
  // An alias is consumed only when it fills a missing canonical key; otherwise it is left as
  // it came, so a run file that carries both keeps what it always carried.
  for (const canonical of Object.keys(KEY_ALIASES)) {
    if (entry[canonical] !== undefined) continue;
    for (const alias of KEY_ALIASES[canonical]) {
      if (entry[alias] !== undefined) { entry[canonical] = entry[alias]; delete entry[alias]; notes.push(`${alias} -> ${canonical}`); break; }
    }
  }
  if (typeof entry.check === 'string') entry.check = entry.check.trim();
  if (typeof entry.severity === 'string') {
    const mapped = SEVERITY_ALIASES[entry.severity.trim().toUpperCase()];
    if (mapped) { if (mapped !== entry.severity) notes.push(`severity ${entry.severity} -> ${mapped}`); entry.severity = mapped; }
  }
  if (typeof entry.ownership === 'string') entry.ownership = entry.ownership.trim().toLowerCase();
  if (typeof entry.status === 'string') {
    const mapped = STATUS_ALIASES[entry.status.trim().toUpperCase()];
    if (mapped) entry.status = mapped;
  }
  if (typeof entry.design_impact === 'string') entry.design_impact = entry.design_impact.trim().toLowerCase() === 'true';
  return { entry, notes };
}

const catalogCache = new Map();
export function catalogIds(root = PLUGIN_ROOT) {
  if (catalogCache.has(root)) return catalogCache.get(root);
  const all = new Set();
  for (const category of Object.keys(CATALOGS)) {
    if (!existsSync(join(root, CATALOGS[category]))) continue;
    for (const id of readCatalog(category, root)) all.add(id);
  }
  catalogCache.set(root, all);
  return all;
}

// Problems with one FAIL finding beyond the renderer's own required-field rules: a check id
// that is catalog-shaped but absent from every catalog is an invented code.
export function catalogProblem(check, root = PLUGIN_ROOT) {
  if (typeof check !== 'string' || EXEMPT_ID.test(check) || !CATALOG_SHAPED.test(check)) return null;
  const ids = catalogIds(root);
  if (ids.size === 0 || ids.has(check)) return null;
  // `SEC-040` is also satisfied by a catalog row spelled `SEC-040@2` and the reverse.
  const base = check.replace(/@\d+$/, '');
  for (const id of ids) if (id.replace(/@\d+$/, '') === base) return null;
  return `check "${check}" is not in any audit catalog -- a finding carries the catalog's own id`;
}

// `not_applicable` and `unmeasured` as a map keyed by check id -- `{ "SEO-021": "no SEO
// plugin" }` -- is how four of five agents wrote them in a real run, and the array-only reader
// dropped every row, so Step 6.8 saw those checks as never reported. A map becomes the array
// form here; a value may be the reason string or an object carrying it.
function rowsOf(value) {
  if (Array.isArray(value)) return value;
  if (!value || typeof value !== 'object') return [];
  return Object.entries(value).map(([check, v]) => (
    v && typeof v === 'object' && !Array.isArray(v) ? { check, ...v } : { check, reason: typeof v === 'string' ? v : null }
  ));
}

// A note about the scan itself (what a vendor directory held, what was read-only) is not a
// finding: it has no catalog id and no defect. The report prints `scope_notes` (a limit of a result
// its reader has to know) and `vendor_notes` (what vendor code held); `notes` is for whoever runs the
// audit, and stays out of the document. A note
// put in `findings` as `check: "VENDOR"` / `status: "INFO"` is moved to `vendor_notes`, or to
// `notes` when it is not about vendor code, and never counted as a finding. A catalog id with status INFO stays a problem: that is a
// finding whose status was confused with its severity, and moving it would hide it.
const NOTE_CHECK = /^(VENDOR|NOTES?|INFO)$/i;
const NOTE_STATUS = /^(INFO|NOTE)$/i;
// A row only moves when its status says it is a note (INFO, NOTE) or says nothing: a
// `VENDOR` row marked FAIL claims a defect, and is refused instead of silently dropped.
function isScanNote(entry) {
  if (!entry || typeof entry !== 'object' || typeof entry.check !== 'string') return false;
  if (CATALOG_SHAPED.test(entry.check.trim())) return false;
  const status = String(entry.status ?? '').trim();
  if (NOTE_STATUS.test(status)) return true;
  return status === '' && NOTE_CHECK.test(entry.check.trim());
}
function noteStrings(value) {
  const list = Array.isArray(value) ? value : value === undefined || value === null ? [] : [value];
  return list.map((v) => (typeof v === 'string' ? v : v && typeof v === 'object' ? String(v.message ?? v.note ?? JSON.stringify(v)) : String(v)))
    .map((v) => v.trim()).filter(Boolean);
}

// Normalize one agent report object ({category, checks_executed, findings[], passes?}) and
// return { category, executed[], findings[] (FAIL), unmeasured[], na[], passes[], problems[],
// notes[] (alias translations), scope_notes[] and vendor_notes[] (printed in the report's scope),
// agent_notes[] (for whoever runs the audit, never in the document), measurements[],
// paths (`paths_covered`, or null when the report does not limit itself) }.
export function normalizeReport(report, label = 'report') {
  const problems = [];
  const notes = [];
  const out = { category: null, executed: [], findings: [], unmeasured: [], na: [], passes: [], problems, notes, scope_notes: [], vendor_notes: [], agent_notes: [], measurements: [], paths: null };
  if (!report || typeof report !== 'object' || Array.isArray(report)) {
    problems.push(`${label} is not an object`);
    return out;
  }
  out.category = canonicalCategory(report.category ?? report.agent ?? '') ?? null;
  const exec = report.checks_executed ?? report.checksExecuted ?? [];
  if (!Array.isArray(exec)) problems.push(`${label} "checks_executed" must be an array of check ids`);
  else out.executed = exec.filter((x) => typeof x === 'string').map((x) => x.trim());
  const paths = report.paths_covered;
  if (Array.isArray(paths) && paths.every((path) => typeof path === 'string' && path.trim())) out.paths = paths;
  else if (paths !== undefined && paths !== null) problems.push(`${label} "paths_covered" must be an array of paths`);
  const listed = (key) => rowsOf(report[key]);
  out.scope_notes.push(...noteStrings(report.scope_notes));
  out.vendor_notes.push(...noteStrings(report.vendor_notes));
  out.agent_notes.push(...noteStrings(report.notes));
  const passList = [...listed('passes'), ...listed('checks_passed'), ...listed('passed')];
  for (const item of passList) {
    const { entry } = normalizeEntry(typeof item === 'string' ? { check: item, status: 'PASS' } : item);
    if (entry && typeof entry.check === 'string') out.passes.push({ check: entry.check, resource: entry.resource ?? null });
  }
  const sources = [
    [listed('findings'), 'findings', 'FAIL'],
    [listed('unmeasured'), 'unmeasured', 'UNMEASURED'],
    [listed('not_applicable'), 'not_applicable', 'N/A'],
  ];
  for (const [rows, key, fallback] of sources) {
    rows.forEach((raw, index) => {
      const { entry, notes: n } = normalizeEntry(raw);
      notes.push(...n);
      const where = `${label} ${key}[${index}]`;
      if (!entry || typeof entry !== 'object' || Array.isArray(entry)) { problems.push(`${where} is not an object`); return; }
      if (key === 'findings' && isScanNote(entry)) {
        const key = /^vendor$/i.test(entry.check.trim()) ? 'vendor_notes' : 'agent_notes';
        out[key].push(...noteStrings(entry.message ?? entry.evidence ?? entry.check));
        notes.push(`${entry.check} row moved from findings to ${key}`);
        return;
      }
      if (key === 'findings' && typeof entry.check === 'string' && NOTE_CHECK.test(entry.check.trim())) {
        problems.push(`${where} "${entry.check}" is not a check id -- a note about the scan goes in "notes", a defect carries its catalog id`);
        return;
      }
      if (typeof entry.check !== 'string' || !entry.check) { problems.push(`${where} has no "check" id (aliases accepted: ${KEY_ALIASES.check.join(', ')})`); return; }
      if (entry.status !== undefined && !STATUSES.includes(entry.status)) { problems.push(`${entry.check} has status "${entry.status}" -- expected ${STATUSES.join(', ')}`); return; }
      const status = entry.status ?? fallback;
      if (status === 'PASS') out.passes.push({ check: entry.check, resource: entry.resource ?? null });
      else if (status === 'UNMEASURED') out.unmeasured.push({ check: entry.check, reason: entry.reason ?? null });
      else if (status === 'N/A') out.na.push({ check: entry.check, reason: entry.reason ?? null });
      else {
        const problem = catalogProblem(entry.check);
        if (problem) problems.push(`${entry.check}: ${problem}`);
        if (out.category && !entry.category) entry.category = out.category;
        out.findings.push(entry);
      }
    });
  }
  const failing = new Set(out.findings.map((f) => f.check));
  const rows = report.measurements ?? [];
  if (!Array.isArray(rows)) problems.push(`${label} "measurements" must be an array`);
  else rows.forEach((row, index) => {
    const problem = measurementProblem(row);
    if (problem) { problems.push(`${label} measurements[${index}] ${problem}`); return; }
    if (row.failing > 0 && !failing.has(row.check)) problems.push(`${row.check} counts ${row.failing} failing but the report has no finding for it`);
    if (row.failing === 0 && failing.has(row.check)) problems.push(`${row.check} counts 0 failing but the report has a finding for it`);
    out.measurements.push(row);
  });
  // A counted check that only says it ran has measured nothing anyone can compare.
  const counted = new Set(out.measurements.filter((m) => m.measured > 0 || m.total === 0).map((m) => m.check));
  const silent = new Set([...out.executed, ...out.passes.map((p) => p.check)]
    .filter((id) => COUNTED_CHECKS.has(id) && !counted.has(id) && !failing.has(id)));
  out.executed = out.executed.filter((id) => !silent.has(id));
  out.passes = out.passes.filter((p) => !silent.has(p.check));
  const answered = new Set([...out.unmeasured, ...out.na].map((e) => e.check));
  for (const id of silent) if (!answered.has(id)) out.unmeasured.push({ check: id, reason: NO_COUNT_REASON });
  // The same check listed as a pass and as a failure of the same thing is an agent that
  // could not decide; refusing it here is cheaper than a report that says both.
  for (const finding of out.findings) {
    const clash = out.passes.find((p) => p.check === finding.check && (p.resource ?? null) === (finding.resource ?? null));
    const bare = out.passes.find((p) => p.check === finding.check && p.resource === null);
    if (clash || bare) problems.push(`${finding.check} is reported both as a finding and as a pass -- one or the other`);
  }
  return out;
}

// A directory of agent reports (*.json) or a single file; a file may hold one report or an
// array of them (shards of one category). Returns [{ label, report, shard }]; `shard` is true for
// a file named `wp-audit-<agent>-<shard>.json`, whose agent was given part of the code, and for
// each report of a category that its file holds more than once.
// In a directory only the agents' result files count: `wp-audit-<agent>.json`, or
// `wp-audit-<agent>-<shard>.json`. Agents also leave auxiliary JSON beside them (an
// accessibility target list, a second copy of a report, measurement dumps); reading those as
// reports made the normalizer reject them. Skipped names go to stderr, once, briefly.
// A path that is one file is read whatever it is called.
export const AGENT_REPORT_FILE = /^wp-audit-.+\.json$/;

export function loadReports(path) {
  const files = [];
  const skipped = [];
  const st = statSync(path);
  if (st.isDirectory()) {
    for (const name of readdirSync(path).sort()) {
      if (!name.endsWith('.json')) continue;
      if (AGENT_REPORT_FILE.test(name)) files.push(join(path, name));
      else skipped.push(name);
    }
    if (skipped.length) console.error(`audit-schema: ignored ${skipped.length} non-report JSON file(s) in ${path} (only wp-audit-*.json are agent reports; keep measurements in a measurements/ subdirectory): ${skipped.join(', ')}`);
  } else files.push(path);
  const out = [];
  for (const file of files) {
    let data;
    try { data = JSON.parse(readFileSync(file, 'utf8')); } catch (error) { throw new Error(`${file} is not valid JSON: ${error.message}`); }
    // A report with no `category` (or `agent`) takes it from its file name, `wp-audit-<x>.json`:
    // dispatch names each agent's file that way, and in a real run four of five reports left
    // the key out, which made Step 6.8 unable to say whose catalog they covered.
    const fromName = canonicalCategory(basename(file, '.json'));
    const named = (r) => (fromName && r && typeof r === 'object' && !Array.isArray(r) && r.category === undefined && r.agent === undefined ? { category: fromName, ...r } : r);
    const shard = !fromName && Object.keys(CATALOGS).concat(Object.keys(CATEGORY_ALIASES)).some((name) => basename(file).startsWith(`wp-audit-${name}-`));
    const push = (entries) => {
      const categories = entries.map(({ report }) => canonicalCategory(report?.category ?? report?.agent));
      entries.forEach((entry, i) => out.push({ ...entry, shard: shard || categories.filter((one) => one === categories[i]).length > 1 }));
    };
    if (Array.isArray(data)) push(data.map((r, i) => ({ label: `${file}[${i}]`, report: named(r) })));
    else if (data && typeof data === 'object' && !Array.isArray(data.findings) && !data.checks_executed && typeof data === 'object' && Object.values(data).every((v) => v && typeof v === 'object')) {
      // { security: {...}, seo: {...} }
      push(Object.entries(data).map(([key, value]) => ({ label: `${file}#${key}`, report: { category: key, ...value } })));
    } else push([{ label: file, report: named(data) }]);
  }
  return out;
}
