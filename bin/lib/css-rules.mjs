/**
 * css-rules.mjs: a brace-depth reader of CSS source, shared by the static CSS lints.
 *
 * Not a full parser: it reads what the lints need, every style rule with its selector
 * resolved through nesting, the text of its own declarations, the at-rules around it and
 * the line it starts on. Used by css-contour-lint.mjs and css-leak-check.mjs; family-lint.mjs
 * and editor-palette.mjs take only blankCss().
 */

// ── CSS: a brace-depth walk over every rule ─────────────────────────────────
// Each rule is read for its OWN declarations: a nested block (`&:hover { }`, a nested
// selector, an @media inside a rule) is its own rule, and the text around it still belongs
// to the parent. A regex over innermost `{ }` pairs swallowed any rule that had a nested
// block, so its border, radius and background were never read. At-rule blocks (@media,
// @supports, @layer, @container) are transparent: their children keep the enclosing
// selector. Comments are blanked and braces or semicolons inside strings neutralised first,
// both length-preserving, so every offset still points at the source line.
export function blankCss(text) {
  // One pass, whichever starts first: a glob in a string (`@source "../inc/*.php"`) opens no
  // comment, and a quote inside a comment opens no string.
  return text.replace(/\/\*[\s\S]*?\*\/|"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'/g, (m) =>
    m.startsWith('/*') ? m.replace(/[^\n]/g, ' ') : m.replace(/[{};]/g, ' '),
  );
}
/** Splits a selector list on top-level commas: `:is(.a, .b) .c` is one selector. */
export function splitList(sel) {
  const out = [];
  let depth = 0;
  let cur = '';
  for (const ch of sel) {
    if (ch === '(' || ch === '[') depth++;
    else if (ch === ')' || ch === ']') depth = Math.max(0, depth - 1);
    if (ch === ',' && depth === 0) {
      out.push(cur);
      cur = '';
    } else cur += ch;
  }
  out.push(cur);
  return out.map((x) => x.trim()).filter(Boolean);
}
export function resolveSelector(parent, own) {
  if (!parent) return own;
  const out = [];
  for (const p of splitList(parent))
    for (const c of splitList(own)) out.push(c.includes('&') ? c.replace(/&/g, p) : `${p} ${c}`);
  return out.join(', ');
}
/**
 * [{ selector, body, idx, start, ctx }] for every style rule, `selector` resolved through nesting.
 * `idx` is the offset of its `{`, `start` the offset of its selector, `ctx` the preludes of the
 * at-rules around it, outermost first (`@media (min-width: 64rem)`, `@layer components`).
 */
export function parseCss(raw, offset = 0) {
  const text = blankCss(raw);
  const rules = [];
  const root = { selector: '', at: true, own: '', pending: '', prelude: '' };
  const stack = [root];
  const effective = () => {
    for (let i = stack.length - 1; i >= 0; i--) if (!stack[i].at) return stack[i].selector;
    return '';
  };
  for (let i = 0; i < text.length; i++) {
    const ch = text[i];
    const top = stack[stack.length - 1];
    if (ch === '{') {
      const prelude = top.pending.trim();
      top.pending = '';
      const start = top.pstart ?? offset + i;
      top.pstart = undefined;
      const at = prelude.startsWith('@');
      stack.push({ selector: at ? '' : resolveSelector(effective(), prelude), at, own: '', pending: '', idx: offset + i, start, prelude });
    } else if (ch === '}') {
      if (stack.length === 1) continue; // stray brace
      const done = stack.pop();
      done.own += done.pending;
      if (!done.at && done.selector) {
        const ctx = stack.filter((f) => f.at && f.prelude).map((f) => f.prelude.replace(/\s+/g, ' '));
        rules.push({ selector: done.selector, body: done.own, idx: done.idx, start: done.start, ctx });
      }
      stack[stack.length - 1].pending = '';
      stack[stack.length - 1].pstart = undefined;
    } else if (ch === ';') {
      top.own += top.pending + ';';
      top.pending = '';
      top.pstart = undefined;
    } else {
      if (top.pstart === undefined && !/\s/.test(ch)) top.pstart = offset + i;
      top.pending += ch;
    }
  }
  return rules;
}
export function readDecls(body) {
  const decl = {};
  const apply = [];
  const important = new Set();
  for (const part of body.split(';')) {
    const a = part.trim().match(/^@apply\s+(.+)$/);
    if (a) {
      apply.push(...a[1].split(/\s+/).filter(Boolean));
      continue;
    }
    const d = part.match(/^\s*([\w-]+)\s*:\s*([\s\S]+?)\s*$/);
    if (d) {
      const name = d[1].toLowerCase();
      decl[name] = d[2].replace(/\s*!\s*important\s*$/i, '');
      if (/!\s*important\s*$/i.test(d[2])) important.add(name);
    }
  }
  return { decl, apply, important };
}
