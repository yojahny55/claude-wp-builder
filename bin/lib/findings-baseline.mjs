/**
 * findings-baseline.mjs: which blocking findings of a demo-verify walk are new against an
 * earlier findings.json (`demo-verify.mjs --baseline`). No browser and no file access.
 *
 * A finding is identified by what is wrong and where, never by a measured position: `y`, `max`
 * and pixel widths move when the content above them changes. Names repeat on a real page (two
 * sections of one class, ten `div` boxes), so the second of a name is `name [2]`: a defect that
 * reaches one more of them is new. When something of the same name is inserted before an old
 * defect its number shifts and it reads as new; that side is the safe one.
 *
 * An overflow or a breakpoint gap names several boxes and each is its own key, so fixing one does
 * not make the others new. They come from `boxes`, the whole list, not from the five in `culprits`.
 */

/** Path and query: the origin is an ephemeral local port, or the same site on another host. */
export function pageKey(url) {
  try { const u = new URL(url); return u.pathname + u.search; } catch { return String(url); }
}

/** The settings that decide what a walk can find. Two walks compare only when these agree. */
export const RUN_KEYS = ['widths', 'positions', 'motion', 'gaps'];

const nth = (name, n) => (n > 1 ? `${name} [${n}]` : name);
/** `['div', 'div', 'a']` -> `['div', 'div [2]', 'a']` */
function numbered(names) {
  const seen = new Map();
  return names.map((name) => { seen.set(name, (seen.get(name) ?? 0) + 1); return nth(name, seen.get(name)); });
}
/** Both lists as one: each name as many times as the list that holds most of it. */
export function mergeBoxes(a, b) {
  const left = [...a];
  const extra = b.filter((name) => { const i = left.indexOf(name); if (i === -1) return true; left.splice(i, 1); return false; });
  return [...a, ...extra];
}
/** Printing a finding: what only tells findings apart stays in the file. */
export const forPrint = (key, value) => (['boxes', 'nth', 'index', 'known'].includes(key) ? undefined : value);

const headOf = (f) => `${f.kind} ${f.pass} ${f.width}px`;

/** The blocking findings of a page, each with its keys: [{ finding, keys }]. */
export function pageKeys(findings) {
  const rows = findings.filter((f) => !f.advisory);
  // One clipped element gives a row in every section walked, so it is told apart by its index
  // among the elements with that text, not by the section or by the number of rows.
  const clipped = new Map();
  for (const f of rows) if (f.kind === 'clipped-copy') {
    const id = `${headOf(f)} "${f.text}"`;
    clipped.set(id, [...new Set([...(clipped.get(id) ?? []), f.index])].sort((a, b) => a - b));
  }
  const cues = new Map();
  return rows.map((f) => {
    const head = headOf(f);
    let parts;
    if (f.kind === 'no-engine' || f.kind === 'dead-scroll') parts = [nth(f.section, f.nth)];
    else if (f.kind === 'clipped-copy') parts = [nth(`"${f.text}"`, clipped.get(`${head} "${f.text}"`).indexOf(f.index) + 1)];
    else if (f.kind === 'cue-never-peaks') {
      const id = `${head} "${f.text}"`;
      cues.set(id, (cues.get(id) ?? 0) + 1);
      parts = [nth(`"${f.text}"`, cues.get(id))];
    } else if (f.kind === 'container-noop') parts = [f.selector];
    else {
      parts = numbered(f.boxes ?? []);
      if (f.kind === 'breakpoint-gap' && f.overflow) parts.push('page overflow');
    }
    return { finding: f, keys: parts.length ? parts.map((p) => `${head} ${p}`) : [head] };
  });
}

/** Why a parsed file cannot be a baseline for this run, or ''. */
export function baselineProblem(base, run) {
  if (!base || typeof base !== 'object' || !Array.isArray(base.pages) || base.pages.some((p) => typeof p?.url !== 'string' || !Array.isArray(p.findings))) return 'it is not a demo-verify findings.json';
  if (!base.run || typeof base.run !== 'object') return 'it does not record how it was walked (an older demo-verify wrote it); take it again with this one';
  const off = RUN_KEYS.filter((k) => base.run[k] !== run[k]);
  return off.length ? `it was walked with ${off.map((k) => `${k} ${JSON.stringify(base.run[k])}, not ${JSON.stringify(run[k])}`).join('; ')}` : '';
}

/** A page the walk did not finish, and a gap it did not measure. */
const crashed = (page) => page.findings.some((f) => f.kind === 'page-crashed');
const gapMissed = (page, f) => f.kind === 'breakpoint-gap' && (page.gapsUnmeasured === true || (page.gapsUnmeasured ?? []).includes(f.width));

/**
 * Marks every known blocking finding of `report` with `known: true` and returns
 * { fresh, unseen, known, fixed: [{page, key}], newPages, missingPages }.
 * A crash is never known. What this walk did not measure is not fixed either: everything on a
 * page that crashed, and the gaps in `page.gapsUnmeasured` (`true` for all, or their widths).
 * The same blind spots in the baseline cannot prove a finding old: it stays in `fresh`, which
 * blocks, and `unseen` counts it so the output can say why.
 */
export function compareToBaseline(base, report) {
  const before = new Map(base.pages.map((p) => [pageKey(p.url), p]));
  const out = { fresh: 0, unseen: 0, known: 0, fixed: [], newPages: [], missingPages: [] };
  const seen = new Set();
  for (const page of report.pages) {
    const name = pageKey(page.url);
    seen.add(name);
    if (!before.has(name)) out.newPages.push(name);
    const old = pageKeys(before.get(name)?.findings ?? []);
    const was = new Set(old.flatMap((r) => r.keys));
    const now = pageKeys(page.findings);
    const is = new Set(now.flatMap((r) => r.keys));
    for (const { finding, keys } of now) {
      if (finding.kind !== 'page-crashed' && keys.every((k) => was.has(k))) { finding.known = true; out.known++; continue; }
      out.fresh++;
      const earlier = before.get(name);
      if (earlier && finding.kind !== 'page-crashed' && (crashed(earlier) || gapMissed(earlier, finding))) out.unseen++;
    }
    if (crashed(page)) continue;
    const fixed = new Set();
    for (const { finding, keys } of old) {
      if (gapMissed(page, finding)) continue;
      for (const k of keys) if (!is.has(k)) fixed.add(k);
    }
    for (const key of fixed) out.fixed.push({ page: name, key });
  }
  out.missingPages = [...before.keys()].filter((k) => !seen.has(k));
  return out;
}
