#!/usr/bin/env node
/**
 * image-gen.mjs: fill a craft demo's image slots, from a client file or from a
 * generation API, without ever billing twice for the same plate.
 *
 * This is code rather than prose in wp-demo.md for one reason: prose telling
 * Claude to curl an API passes the key through a shell invocation on every
 * build, where it lands in the transcript, in shell history, and in any hook
 * that logs commands. Here the key is read from process.env in-process, so no
 * invocation exists for anything to log.
 *
 * Exit codes: 0 clean, 2 the input was refused before any request (a missing,
 * unreadable or non-object plan file, an unknown provider, a gap with both or neither of
 * prompt/use, two `use` files that share a basename, a composed prompt that
 * no longer matches the one plan showed and the operator approved, or an estimate
 * over the plan's `max_usd`), 3 no key (nothing written,
 * nothing billed), 4 one or more slots failed after work began.
 */
import './lib/stdio-blocking.mjs';
import { readFileSync, writeFileSync, existsSync, mkdirSync, copyFileSync, renameSync, unlinkSync, realpathSync } from 'node:fs';
import { resolve, join, dirname, basename, isAbsolute } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { createHash } from 'node:crypto';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const COMPOSITIONS = join(ROOT, 'skills/wp-demo-craft/compositions');

// The key must never reach stdout or stderr - not through an error message and
// not through a stack frame that captured a header object. Every write funnels
// through scrub(), so a future adapter cannot reintroduce the leak by being
// careless in its own error path.
function scrub(s) {
  let out = String(s);
  for (const v of [process.env.GEMINI_API_KEY, process.env.OPENAI_API_KEY]) {
    if (v) out = out.split(v).join('[redacted]');
  }
  return out;
}
const say = (s) => console.log(scrub(s));
const warn = (s) => console.error(scrub(s));

// Every <img src="{{slot}}"> in a composition declares its own crop. Reading
// width/height off the tag is what keeps the requested aspect from drifting
// away from what the CSS will actually display.
export function slotsOf(composition) {
  const file = join(COMPOSITIONS, composition, 'section.html');
  const html = readFileSync(file, 'utf8');
  const out = [];
  for (const tag of html.match(/<img\b[^>]*>/gi) || []) {
    const slot = /\bsrc="\{\{([A-Za-z0-9_]+)\}\}"/.exec(tag);
    const w = /\bwidth="(\d+)"/.exec(tag);
    const h = /\bheight="(\d+)"/.exec(tag);
    if (slot && w && h) out.push({ slot: slot[1], width: +w[1], height: +h[1] });
  }
  return out;
}

const GOOGLE_RATIOS = ['1:1', '3:2', '2:3', '3:4', '4:3', '4:5', '5:4', '9:16', '16:9', '21:9'];
const OPENAI_SIZES = [[1024, 1024], [1536, 1024], [1024, 1536]];

export function snapAspect(width, height, vendor) {
  const want = width / height;
  if (vendor === 'openai') {
    const best = OPENAI_SIZES.reduce((a, b) =>
      Math.abs(b[0] / b[1] - want) < Math.abs(a[0] / a[1] - want) ? b : a);
    return `${best[0]}x${best[1]}`;
  }
  const ratio = (r) => { const [w, h] = r.split(':').map(Number); return w / h; };
  return GOOGLE_RATIOS.reduce((a, b) =>
    Math.abs(ratio(b) - want) < Math.abs(ratio(a) - want) ? b : a);
}

// Smallest offered size at least as wide as the slot declares, capped at 2K: a
// 4K plate costs half again as much, ships megabytes into the media library,
// and is invisible behind object-fit: cover.
const GOOGLE_SIZES = [['512px', 512], ['1K', 1024], ['2K', 2048]];
export function snapSize(width) {
  const hit = GOOGLE_SIZES.find(([, px]) => px >= width);
  return (hit || GOOGLE_SIZES[GOOGLE_SIZES.length - 1])[0];
}

// Estimates, never a bill. Google publishes no per-image figure in its own
// documentation and OpenAI bills tokens rather than images, so both columns are
// approximations that will drift.
const EST_GOOGLE = { '512px': 0.045, '1K': 0.067, '2K': 0.101 };
export function estCost(vendor, size) {
  return vendor === 'openai' ? 0.03 : (EST_GOOGLE[size] ?? 0.101);
}

// `max_usd` is the operator's ceiling for one run of the plan. It lives in the plan file, so
// `run` enforces the number `plan --max-usd` was given and a later `plan` without the flag keeps
// it. It is compared with the estimates above: it stops a plan that is too big, not a bill.
function readCap(plan) {
  const cap = plan.max_usd;
  if (cap === undefined) return null;
  if (typeof cap !== 'number' || !Number.isFinite(cap) || cap < 0) {
    warn(`max_usd in the plan is ${JSON.stringify(cap)}: it must be a number of dollars, 0 or more`);
    process.exit(2);
  }
  return cap;
}
// What generating these gaps would cost: { decided, open, plates }. Priced here for `plan` and
// `run` alike, never read from est_cost, because the provider, a size or a hand-added gap may
// have changed since. A cached plate is free, and gaps with one hash are one plate. A gap with
// neither prompt nor client file yet is `open`: it may still end up free.
function price(gaps, imgDir, vendor, model) {
  const plates = new Map();
  let open = 0;
  for (const g of gaps) {
    if (g.use) continue;
    if (!g.prompt) open += estCost(vendor, g.size);
    else if (!isCached(imgDir, g, model)) plates.set(plateHash(g.prompt_sent, g.aspect, model, g.size), estCost(vendor, g.size));
  }
  return { decided: [...plates.values()].reduce((n, c) => n + c, 0), open, plates: plates.size + gaps.filter((g) => !g.use && !g.prompt).length };
}
function refuseOverCap(total, cap) {
  if (cap === null || total <= cap + 1e-9) return;
  warn(`Over the cap: ~$${total.toFixed(3)} estimated, $${cap} allowed (max_usd). Nothing generated, nothing billed.`);
  warn('Put client files in some slots ("use"), choose compositions with fewer images, or run plan again with a higher --max-usd.');
  process.exit(2);
}

export function plateHash(prompt, aspect, model, size) {
  return createHash('sha256').update(`${prompt}|${aspect}|${model}|${size}`).digest('hex').slice(0, 12);
}

// What is sent is composed here, not pasted by the build. The world preamble
// (BRIEF.md ## World) and the palette (DESIGN.md) are the same for every plate
// of a build, and a prompt that omits either produces a good photograph that
// belongs on some other page. Composing them in code is what makes "verbatim"
// true by construction, and hashing the composed text is what makes a palette
// edit regenerate rather than serve the old plate. Skeleton documented in
// skills/wp-demo-craft/references/image-prompt.md.
export const NEGATIVE = 'NEGATIVE: no text, no letters, no words, no numerals, no logos, no watermark, no UI, no screens showing type. Never stock-photo styling.';

// Regex over the front matter, no YAML dependency - same approach as
// composition-preview.mjs previewTokens(), but lenient where that one is
// strict: indent width, quote style and line endings are not the build's
// contract, and a reader that refused a hand-edited file would drop the COLOUR
// line from every plate and change every hash without anything saying so.
// Null when the file or any of the three colours is absent; the caller says so
// once and composes without it.
export function readDesign(demo) {
  const f = join(demo, 'DESIGN.md');
  if (!existsSync(f)) return null;
  const fm = readFileSync(f, 'utf8').replace(/\r\n?/g, '\n').split('---')[1] || '';
  const pick = (k) => (new RegExp(`^\\s+${k}:\\s*["']?([^"'\\n]+?)["']?\\s*$`, 'm').exec(fm) || [])[1];
  const d = { canvas: pick('canvas'), ink: pick('ink'), accent: pick('accent') };
  return d.canvas && d.ink && d.accent ? d : null;
}

// The whole `## World` section, blockquote markers stripped, as one paragraph.
export function readWorld(demo) {
  const f = join(demo, 'BRIEF.md');
  if (!existsSync(f)) return null;
  // `^## ` under the m flag also stops at a heading on the very next line, so an empty
  // World never swallows the section after it.
  const m = /(?:^|\n)## World[^\n]*\n([\s\S]*?)(?=^## |(?![\s\S]))/m.exec(readFileSync(f, 'utf8').replace(/\r\n?/g, '\n'));
  if (!m) return null;
  const text = m[1].split('\n').map((l) => l.replace(/^>\s?/, '').trim()).filter(Boolean).join(' ');
  return text || null;
}

export function composePrompt(subject, { world, design, aspect }) {
  const lines = [];
  // A plan written before this existed already carries the world in its
  // prompt; do not send it twice.
  if (world && !subject.includes(world)) lines.push(world);
  lines.push(`SUBJECT: ${subject}`);
  lines.push(`FORMAT: ${aspect} background plate; page copy is set over it, so the named empty space stays clear and quiet.`);
  if (design) lines.push(`COLOUR: canvas ${design.canvas}, ink ${design.ink}, one accent ${design.accent} only - grade toward these; no other saturated colour.`);
  lines.push(NEGATIVE);
  return lines.join('\n');
}

function readBuild(demo) {
  const world = readWorld(demo);
  const design = readDesign(demo);
  if (!world) warn('BRIEF.md has no ## World - plates will not share a preamble');
  if (!design) warn('DESIGN.md not read - plates will not be graded to the palette');
  return { world, design };
}

function planPath(demo) { return join(demo, '.image-plan.json'); }
// A missing or unparseable plan is a usage error (exit 2), not a failed slot
// (exit 4): nothing was attempted, so nothing can have been billed.
// The build writes the plan file (wp-demo-run craft-composition); `plan` then
// composes its prompts, so neither command can create a missing one.
function readPlan(demo) {
  let plan;
  try {
    plan = JSON.parse(readFileSync(planPath(demo), 'utf8'));
  } catch (e) {
    warn(`cannot read ${planPath(demo)}: ${e.code || e.message}. The craft build writes it from its composition table.`);
    process.exit(2);
  }
  if (!plan || typeof plan !== 'object' || Array.isArray(plan)) {
    warn(`${planPath(demo)} is not a JSON object`);
    process.exit(2);
  }
  return plan;
}
const ENV_VAR = { google: 'GEMINI_API_KEY', openai: 'OPENAI_API_KEY' };
function parseProvider(plan) {
  const [vendor, model] = String(plan.provider).split('/');
  if (!Object.hasOwn(ENV_VAR, vendor) || !model) {
    warn(`unknown provider "${plan.provider}": expected ${Object.keys(ENV_VAR).map((v) => `${v}/<model>`).join(' or ')}`);
    process.exit(2);
  }
  return [vendor, model];
}
function writePlan(demo, plan) {
  writeFileSync(planPath(demo), JSON.stringify(plan, null, 2) + '\n');
}

function cmdPlan(demo, maxUsd) {
  const plan = readPlan(demo);
  const [vendor, model] = parseProvider(plan);
  if (maxUsd !== null) plan.max_usd = maxUsd;
  const cap = readCap(plan);
  const imgDir = join(demo, 'assets', 'img');
  const build = readBuild(demo);

  // Carry forward anything already authored, keyed by the slot's identity in
  // the build, so re-running plan never discards prompts a human wrote.
  const prior = new Map((plan.gaps || []).map((g) => [`${g.page}|${g.section}|${g.slot}`, g]));

  const gaps = [];
  for (const row of plan.sections || []) {
    for (const s of slotsOf(row.composition)) {
      const aspect = snapAspect(s.width, s.height, vendor);
      const size = vendor === 'openai' ? aspect : snapSize(s.width);
      const was = prior.get(`${row.page}|${row.section}|${s.slot}`) || {};
      const prompt = was.prompt || '';
      const prompt_sent = prompt ? composePrompt(prompt, { ...build, aspect }) : '';
      gaps.push({
        page: row.page,
        section: row.section,
        composition: row.composition,
        slot: s.slot,
        aspect,
        size,
        est_cost: estCost(vendor, size),
        prompt,
        prompt_sent,
        use: was.use || '',
        cached: !!prompt && existsSync(join(imgDir, `gen-${plateHash(prompt_sent, aspect, model, size)}.jpg`)),
      });
    }
  }

  const claimed = new Set(gaps.map((g) => g.use).filter(Boolean));
  plan.gaps = gaps;
  plan.unused_assets = (plan.assets_on_disk || []).filter((a) => !claimed.has(a.path));
  writePlan(demo, plan);

  const cost = price(gaps, imgDir, vendor, model);
  const total = cost.decided + cost.open;
  say(`Image plan - ${cost.plates} plate(s) to generate, ~$${total.toFixed(2)} (${plan.provider})`);
  for (const g of gaps) {
    const state = g.use ? `use ${g.use}` : g.cached ? 'cached' : g.prompt ? 'generate' : 'NEEDS PROMPT';
    say(`  ${g.page}  ${g.section}  ${g.slot}  ${g.aspect}  ${g.size}  ${state}`);
  }
  if (plan.unused_assets.length) {
    say(`  unused docs/ assets: ${plan.unused_assets.map((a) => a.path).join(', ')}`);
  }
  say('Costs are estimates, not a bill.');
  if (cap === null) return;
  say(`Cap: $${cap} (max_usd)`);
  refuseOverCap(cost.decided, cap);
  if (total > cap + 1e-9) say('  over it if every slot marked NEEDS PROMPT is generated: give some of them a client file ("use")');
}

async function cmdRun(demo) {
  const plan = readPlan(demo);
  const [vendor, model] = parseProvider(plan);
  const cap = readCap(plan);
  const imgDir = join(demo, 'assets', 'img');
  mkdirSync(imgDir, { recursive: true });
  const gaps = plan.gaps || [];
  // The composed prompt is what is hashed and sent; `prompt` stays the
  // build's own subject so a re-run of plan carries it forward unchanged.
  // A yes on the plan's table authorised the prompt_sent the plan showed. If
  // BRIEF.md or DESIGN.md changed since, the recomposed text is one nobody
  // approved, and billing on it is the thing the approval step exists to
  // prevent - refuse before any request, like the ambiguity check below. A gap
  // with no recorded prompt_sent is the documented bespoke-section path (added
  // by hand, never planned); that is composed here and said, not refused.
  const build = readBuild(demo);
  for (const g of gaps) {
    if (!g.prompt) continue;
    const now = composePrompt(g.prompt, { ...build, aspect: g.aspect });
    if (g.prompt_sent && g.prompt_sent !== now) {
      warn(`${g.page}/${g.section}/${g.slot}: BRIEF.md or DESIGN.md changed since plan, so the composed prompt is not the one approved. Re-run plan and approve the new table.`);
      process.exit(2);
    }
    if (!g.prompt_sent) warn(`${g.page}/${g.section}/${g.slot}: prompt_sent not shown by plan; composed now from the current BRIEF.md and DESIGN.md`);
    g.prompt_sent = now;
  }

  // `use` paths come from assets_on_disk[].path and are relative to the
  // user's WordPress PROJECT (e.g. "docs/logo.png"), not to this plugin's own
  // ROOT (dirname(image-gen.mjs)/..) -- resolving against ROOT would look for
  // the client's file inside the plugin install itself. The project root is
  // the demo folder's own parent: `--demo demo/` is invoked from the project
  // root, so this does not depend on the caller's current working directory.
  const projectRoot = dirname(resolve(demo));

  // Refuse an ambiguous plan before issuing any request. Failing partway
  // through has already cost money; failing here has not.
  for (const g of gaps) {
    const both = g.prompt && g.use;
    const neither = !g.prompt && !g.use;
    if (both || neither) {
      warn(`${g.page}/${g.section}/${g.slot}: set exactly one of "prompt" or "use" (found ${both ? 'both' : 'neither'})`);
      process.exit(2);
    }
  }

  // Two different files sharing a basename would overwrite each other in
  // assets/img, and both slots would report the survivor.
  const seen = new Map();
  for (const g of gaps) {
    if (!g.use) continue;
    const src = resolve(isAbsolute(g.use) ? g.use : resolve(projectRoot, g.use));
    const prev = seen.get(basename(g.use));
    if (prev && prev !== src) {
      warn(`${g.page}/${g.section}/${g.slot}: "use" files share the basename ${basename(g.use)} but are different files; rename one.`);
      process.exit(2);
    }
    seen.set(basename(g.use), src);
  }

  refuseOverCap(price(gaps, imgDir, vendor, model).decided, cap);

  const needsKey = gaps.some((g) => g.prompt && !isCached(imgDir, g, model));
  const envVar = ENV_VAR[vendor];
  const key = process.env[envVar];
  if (needsKey && !key) {
    const n = gaps.filter((g) => g.prompt && !isCached(imgDir, g, model)).length;
    warn(`${n} plate(s) needed, no key for provider ${vendor}.`);
    warn(`  export ${envVar}=...`);
    warn('Stopped. Nothing written, nothing billed.');
    process.exit(3);
  }

  let failed = 0;
  for (const g of gaps) {
    if (g.use) {
      // A real client file is not generated, and must not be recorded as if it
      // were: a false line in the provenance table is worse than none.
      const src = isAbsolute(g.use) ? g.use : resolve(projectRoot, g.use);
      const dest = join(imgDir, basename(g.use));
      try {
        // Same source and destination would truncate the file mid-copy.
        if (resolve(src) !== resolve(dest)) {
          const tmp = `${dest}.tmp-${process.pid}`;
          try { copyFileSync(src, tmp); renameSync(tmp, dest); }
          catch (err) { try { unlinkSync(tmp); } catch {} throw err; }
        }
        g.result = { file: `assets/img/${basename(g.use)}`, generated: false };
        say(`  ${g.slot}: used ${g.use}`);
      } catch (e) {
        // A missing/unreadable "use" file must not abort the whole run: keep
        // every slot already resolved, exactly like a failed generate below.
        failed++;
        g.result = { error: scrub(e.message) };
        warn(`  ${g.slot}: FAILED - ${scrub(e.message)}`);
      }
      continue;
    }
    const hash = plateHash(g.prompt_sent, g.aspect, model, g.size);
    const file = `gen-${hash}.jpg`;
    if (existsSync(join(imgDir, file))) {
      g.result = { file: `assets/img/${file}`, generated: true, cached: true };
      say(`  ${g.slot}: cached (${file})`);
      continue;
    }
    try {
      await generateInto(imgDir, file, { vendor, model, key, g, hash });
      g.result = { file: `assets/img/${file}`, generated: true, cached: false };
      say(`  ${g.slot}: generated (${file})`);
    } catch (e) {
      // Keep every plate already paid for. Discarding billed work to report a
      // tidy failure is worse than the failure.
      failed++;
      g.result = { error: scrub(e.message) };
      warn(`  ${g.slot}: FAILED - ${scrub(e.message)}`);
    }
  }

  writePlan(demo, plan);
  if (failed) {
    warn(`${failed} slot(s) failed. Plates already generated are kept and will not be re-billed.`);
    process.exit(4);
  }
}

function isCached(imgDir, g, model) {
  return !!g.prompt && existsSync(join(imgDir, `gen-${plateHash(g.prompt_sent, g.aspect, model, g.size)}.jpg`));
}

// Exported for direct-import testing: a monkeypatched global.fetch can drive
// this (and callGoogle/callOpenAI below) through every response shape with no
// network call and no key, the same way snapSize is tested directly because a
// CLI-only run cannot distinguish some branches from a stub.
export async function generateInto(imgDir, file, { vendor, model, key, g }) {
  const bytes = vendor === 'openai'
    ? await callOpenAI(model, key, g)
    : await callGoogle(model, key, g);
  // A whitespace/padding-only base64 payload is truthy but decodes to zero
  // bytes, so it survives the `!b64` check inside each vendor call. Writing
  // it would cache an empty file forever behind a plate that was already
  // billed once real generation happens on a later, unrelated run.
  if (!bytes || bytes.length === 0) throw new Error(`${vendor} returned an empty image payload`);
  // Sidecar first, image last, each through a temp file and a rename: the
  // cache test is "the .jpg exists", so a run killed mid-write must never
  // leave a truncated .jpg that every later run treats as already paid for.
  const atomic = (name, data) => {
    const tmp = join(imgDir, `${name}.tmp-${process.pid}`);
    try { writeFileSync(tmp, data); renameSync(tmp, join(imgDir, name)); }
    catch (err) { try { unlinkSync(tmp); } catch { /* never created */ } throw err; }
  };
  atomic(file.replace(/\.jpg$/, '.json'), JSON.stringify({
    model, prompt: g.prompt, prompt_sent: g.prompt_sent, aspect: g.aspect, size: g.size,
    date: new Date().toISOString().slice(0, 10),
    est_cost: g.est_cost,
    synthid: vendor === 'google',
  }, null, 2) + '\n');
  atomic(file, bytes);
}

// One retry, then give up on this slot -- but only for a failure a retry can
// actually fix: a network-level error (fn rejected before any response came
// back, so nothing was attempted server-side) or a transient HTTP 5xx. A 4xx
// is deterministic, and a failure that surfaces AFTER the response already
// reported success means the request was already billed -- retrying either
// just pays twice for one plate. A timeout is not retried either: the request
// was sent and may still be generating (and billing) server-side when the
// client gives up, so a second request could pay twice. Reads e.status and
// e.name rather than the message, so rewording a message can never change
// retry behaviour.
export const FETCH_TIMEOUT_MS = 120000;
export async function once(fn) {
  try {
    return await fn();
  } catch (e) {
    if (e.status && e.status < 500) throw e;
    if (e.name === 'TimeoutError' || e.name === 'AbortError') throw e;
    return await fn();
  }
}

export async function callGoogle(model, key, g) {
  return once(async () => {
    const r = await fetch('https://generativelanguage.googleapis.com/v1beta/interactions', {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-goog-api-key': key },
      body: JSON.stringify({
        model,
        input: [{ type: 'text', text: g.prompt_sent ?? g.prompt }],
        response_format: {
          type: 'image', mime_type: 'image/jpeg',
          aspect_ratio: g.aspect, image_size: g.size,
        },
      }),
      signal: AbortSignal.timeout(FETCH_TIMEOUT_MS),
    });
    // Status only. The response body can echo the request, and the request
    // carries nothing secret, but the headers object does - never format it.
    if (!r.ok) {
      const e = new Error(`google returned HTTP ${r.status}`);
      e.status = r.status;
      throw e;
    }
    try {
      const j = await r.json();
      const b64 = j.output_image?.data
        ?? j.steps?.flatMap((s) => s.content || []).find((c) => c.type === 'image')?.data;
      if (!b64) throw new Error('google returned no image (prompt refused, or an unexpected shape)');
      return Buffer.from(b64, 'base64');
    } catch (e) {
      // The HTTP request already succeeded (r.ok): a parse/shape failure past
      // this point must not look like a transient error to once() above.
      e.status = e.status ?? r.status;
      throw e;
    }
  });
}

export async function callOpenAI(model, key, g) {
  return once(async () => {
    const r = await fetch('https://api.openai.com/v1/images/generations', {
      method: 'POST',
      headers: { 'content-type': 'application/json', authorization: `Bearer ${key}` },
      // No response_format: the gpt-image models reject it and always return base64.
      body: JSON.stringify({
        model, prompt: g.prompt_sent ?? g.prompt, size: g.size,
        quality: 'medium', output_format: 'jpeg', n: 1,
      }),
      signal: AbortSignal.timeout(FETCH_TIMEOUT_MS),
    });
    if (!r.ok) {
      const e = new Error(`openai returned HTTP ${r.status}`);
      e.status = r.status;
      throw e;
    }
    try {
      const j = await r.json();
      const b64 = j.data?.[0]?.b64_json;
      if (!b64) throw new Error('openai returned no image (prompt refused, or an unexpected shape)');
      return Buffer.from(b64, 'base64');
    } catch (e) {
      e.status = e.status ?? r.status;
      throw e;
    }
  });
}

// Only dispatch when run as a command, not when imported. Compare REAL paths:
// Node resolves symlinks when loading the module, so import.meta.url is the
// real path while argv[1] keeps the link -- comparing them directly makes a
// symlinked invocation a silent no-op.
const invokedAs = process.argv[1] ? pathToFileURL(realpathSync(process.argv[1])).href : null;
if (invokedAs === import.meta.url) {
  const [, , sub, ...rest] = process.argv;
  // Every argument is a known flag with its value. A typo in --max-usd that was ignored
  // would leave the run without the ceiling the operator asked for.
  const flags = {};
  let badArgs = rest.length % 2 === 1;
  for (let i = 0; i < rest.length; i += 2) {
    if (rest[i] === '--demo' || (rest[i] === '--max-usd' && sub === 'plan')) flags[rest[i]] = rest[i + 1];
    else badArgs = true;
  }
  const demo = badArgs ? null : flags['--demo'];
  const rawCap = flags['--max-usd'];
  if (rawCap !== undefined && !/^\d+(\.\d+)?$/.test(rawCap)) {
    warn(`--max-usd wants a number of dollars such as 0.50, got "${rawCap}"`);
    process.exit(2);
  }

  try {
    if (sub === 'plan' && demo) cmdPlan(demo, rawCap === undefined ? null : Number(rawCap));
    else if (sub === 'run' && demo) await cmdRun(demo);
    else {
      warn('usage: image-gen.mjs plan --demo <dir> [--max-usd <n>] | run --demo <dir>');
      process.exit(2);
    }
  } catch (e) {
    warn(e.stack || e.message);
    process.exit(4);
  }
}
