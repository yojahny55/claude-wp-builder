#!/usr/bin/env node
/**
 * wp-config.mjs: the one gate every command that reads .wp-create.json passes through.
 *
 * Exit codes are fixed and are part of the contract: 0 ok, 1 invalid or refused,
 * 2 a migration is available, 3 there is no manifest. `drift` adds 4: the manifest
 * validates but no longer describes the site. `gitignore-check` also uses 4: tool state
 * paths are listed that git would commit; `git-init` uses 4 when the dry-run summary found secret-looking files. `require-origin` adds 5: the site is adopted
 * (a third-party theme this plugin did not build) and the calling builder must stop.
 * `doctor` runs every read-only check in one call and uses the same numbers, worst first:
 * 3, 1, 4, 2, 0.
 */
import './lib/stdio-blocking.mjs';
import {
  readFileSync, existsSync, writeFileSync, copyFileSync, mkdirSync, renameSync, unlinkSync, rmdirSync, statSync, readdirSync, realpathSync,
} from 'node:fs';
import { join, resolve, dirname, basename } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import { homedir } from 'node:os';
import { createHash } from 'node:crypto';
import {
  CURRENT_VERSION, MANIFEST_NAME, LOCAL_NAME, detectVersion, versionProblem, validateManifest, migrateManifest,
  renderContext, spliceContext, contextDrift, resolveSecret, getKey, SECRETS, validateProfile,
  supersedeProseDecisions, testedVerdicts, isAdopted, scopeExternal,
} from './lib/manifest.mjs';
import {
  detectWrapper, runProbe, buildManifest, isWordPressRoot, manifestDrift, isTransientWrapper,
  isPluginListDrift, pluginSlug, isScaffoldManifest, carryOver, detectStack, refreshManifest, needsCodeHome, planCodeHome,
  themeModsSteps, CODE_HOME_KINDS, stackWithParked, STACK_SIGNATURES,
  readEnvsyncEnvironments, proposeEnvironments, envsyncActive,
} from './lib/adopt.mjs';

// Every manifest write goes through here: the bytes land in a sibling temp file and are
// renamed over the target, so a reader (or a parallel builder) sees the old file or the
// new one, never a half-written one. rename(2) is atomic within a directory.
// Every read-modify-write of the manifest takes withLock (`set`, `env-set`, `keep-inactive`,
// `remove-plugin`, `migrate`, and `code-home` around its write only, after its probe). render-context writes CLAUDE.md, not the manifest,
// and adopt and refresh stay single-writer by contract: they run a WP-CLI probe of up to two
// minutes, longer than the 30 s staleness window. The temp name carries the pid, so concurrent
// writers never share a temp file.
function sweepOrphans(dir, prefix, suffixOk, maxAgeMs) {
  // A writer killed between create and rename/rmdir leaves its temp file or aside directory
  // behind. Anything this old belongs to a dead process (a live write takes milliseconds).
  let names = [];
  try { names = readdirSync(dir); } catch { return; }
  for (const n of names) {
    if (!n.startsWith(prefix) || !suffixOk(n)) continue;
    const p = join(dir, n);
    try {
      const st = statSync(p);
      if (Date.now() - st.mtimeMs <= maxAgeMs) continue;
      if (st.isDirectory()) rmdirSync(p); else unlinkSync(p);
    } catch { /* raced with its owner or another sweeper */ }
  }
}

function writeAtomic(file, data) {
  sweepOrphans(dirname(file), `${basename(file)}.`, (n) => n.endsWith('.tmp'), 60000);
  const tmp = `${file}.${process.pid}.${Date.now()}.tmp`;
  try {
    writeFileSync(tmp, data);
    renameSync(tmp, file);
  } catch (err) {
    try { unlinkSync(tmp); } catch { /* nothing to clean */ }
    throw err;
  }
}

// Serializes read-modify-write cycles (`set`) across processes. An atomic rename stops torn
// reads but not lost updates: two writers that both read before either writes would each
// overwrite the other's key. mkdir is the portable atomic test-and-set; a lock older than
// 30 s belongs to a dead writer and is taken over.
const sleepBuf = new Int32Array(new SharedArrayBuffer(4));
function withLock(file, fn) {
  const lock = `${file}.lock`;
  sweepOrphans(dirname(file), `${basename(lock)}.stale.`, () => true, 60000);
  const deadline = Date.now() + 10000;
  for (;;) {
    try { mkdirSync(lock); break; } catch (err) {
      if (err.code !== 'EEXIST') throw err;
      try {
        if (Date.now() - statSync(lock).mtimeMs > 30000) {
          // Move the stale lock aside under a unique name first (rename is atomic), then
          // re-check the age of what we actually moved. The aside copy is always removed,
          // never renamed back: rename(2) onto an empty directory replaces it on POSIX, so
          // restoring could destroy a lock another process acquired in the meantime. If we
          // moved a fresh lock, re-create the lock path with mkdir, which fails (EEXIST)
          // instead of replacing when someone else holds it. The window this leaves is a few
          // microseconds; a holder releases by path, so it cannot be closed without owner files.
          const aside = `${lock}.stale.${process.pid}.${Date.now()}`;
          renameSync(lock, aside);
          const fresh = Date.now() - statSync(aside).mtimeMs <= 30000;
          rmdirSync(aside);
          if (fresh) { try { mkdirSync(lock); } catch { /* someone else holds it now */ } }
          continue;
        }
      } catch { continue; }
      if (Date.now() > deadline) { warn(`could not lock ${file}: another writer holds ${lock}`); process.exit(1); }
      Atomics.wait(sleepBuf, 0, 0, 50); // sleeps without spinning the CPU
    }
  }
  // process.exit() inside a locked command skips the finally below; an exit handler releases
  // the lock on that path too, so a refused command does not make the next writer wait.
  const release = () => { try { rmdirSync(lock); } catch { /* already gone */ } };
  process.once('exit', release);
  try { return fn(); } finally { process.removeListener('exit', release); release(); }
}

// A missing manifest is refused before the lock: mkdir of the lock under a directory that does
// not exist would throw ENOENT, and the commands that branch on exit 3 would see a stack trace.
const locked = (projectPath, fn) => {
  const file = join(resolve(projectPath), MANIFEST_NAME);
  if (!existsSync(file)) loadManifest(projectPath); // warns and exits 3
  return withLock(file, fn);
};

// The one list of files this plugin writes into a site root that are working state, not
// source: regenerable, machine-specific or secret. Anything new the plugin writes there
// is registered here (tests/checks/state-files-gitignore.sh), and every command that
// proposes an ignore reads this list through `gitignore-check`.
// `when` limits an entry to roots where it applies.
const TOOL_STATE_PATHS = [
  { rule: '.wp-audit/', probe: '.wp-audit/x', why: 'audit reports and suite results' },
  { rule: '.wp-audit-findings.json', probe: '.wp-audit-findings.json', why: 'the /wp-audit findings ledger' },
  { rule: '.wp-create.local.json', probe: '.wp-create.local.json', why: 'local secrets override' },
  { rule: '.wp-create.json.bak*', probe: '.wp-create.json.bak-x', why: 'manifest backups (older versions wrote them here; now kept outside the root)' },
  { rule: '.wp-create.json.*.tmp', probe: '.wp-create.json.1.2.tmp', why: 'atomic-write temp files left by a killed writer' },
  { rule: '.wp-create.json.lock*', probe: '.wp-create.json.lock.stale.1.2/x', why: 'manifest write lock and its stale asides' },
  { rule: '.wp-create.json.v*.bak', probe: '.wp-create.json.v1.bak', why: 'manifest migration backups' },
  { rule: '.htaccess.bak-*', probe: '.htaccess.bak-20260101000000', why: 'backups of a local-clone .htaccess the clone preflight extended' },
  {
    rule: '/wp-content/plugins/robin-image-optimizer/libs/factory/bootstrap/assets/cache/',
    probe: 'wp-content/plugins/robin-image-optimizer/libs/factory/bootstrap/assets/cache/x',
    why: 'Robin Image Optimizer runtime cache',
    when: 'wp-content/plugins/robin-image-optimizer',
  },
  {
    rule: '/wp-content/plugins/robin-image-optimizer/.phpunit.result.cache',
    probe: 'wp-content/plugins/robin-image-optimizer/.phpunit.result.cache',
    why: 'Robin Image Optimizer test-run state',
    when: 'wp-content/plugins/robin-image-optimizer',
  },
];

// With --json, stdout carries exactly one JSON document: every `ok:`/`note:` line a command
// would print is collected here and returned inside it instead.
let jsonMode = false;
const jsonNotes = [];
const say = (s) => { if (jsonMode) jsonNotes.push(s); else console.log(s); };
const warn = (s) => console.error(s);

// Manifest backups live outside the docroot: a copy of .wp-create.json beside the site is
// served by the web server and read by anyone who guesses its name, and it is working state
// git would commit. One private directory per site root, newest BACKUP_KEEP files kept.
const BACKUP_KEEP = 20;
function backupManifest(root, file) {
  const base = process.env.WP_BUILDER_BACKUP_DIR
    || join(process.env.XDG_STATE_HOME || join(homedir(), '.local', 'state'), 'wp-builder-backups');
  const dir = join(base, `${basename(root)}-${createHash('sha1').update(root).digest('hex').slice(0, 8)}`);
  mkdirSync(dir, { recursive: true, mode: 0o700 });
  const bak = join(dir, `${MANIFEST_NAME}.bak-${new Date().toISOString().replace(/[:.]/g, '-')}`);
  copyFileSync(file, bak);
  try {
    const old = readdirSync(dir).filter((n) => n.startsWith(`${MANIFEST_NAME}.bak-`)).sort().slice(0, -BACKUP_KEEP);
    for (const n of old) unlinkSync(join(dir, n));
  } catch { /* pruning is best effort */ }
  return bak;
}

function claudeMdPath(projectPath) {
  return join(resolve(projectPath), '.claude', 'CLAUDE.md');
}

// JSON.parse's own error message can embed up to ~20 raw bytes of the file's own
// content as a quoted snippet (`Unexpected token 's', "{"a":supersecre"... is not
// valid JSON`) -- unsafe to echo verbatim for a file that might hold a secret, which
// LOCAL_NAME (.wp-create.local.json) always might. Report the file and, when the
// message states one, the numeric position -- never the parser's own message text.
function jsonParseErrorLocation(err) {
  const m = /position (\d+)(?: \(line (\d+) column (\d+)\))?/.exec(err.message ?? '');
  if (!m) return 'at an unreported position';
  return m[2] ? `at line ${m[2]}, column ${m[3]}` : `at position ${m[1]}`;
}

function loadManifest(projectPath) {
  const file = join(resolve(projectPath), MANIFEST_NAME);
  if (!existsSync(file)) {
    warn(`no ${MANIFEST_NAME} at ${resolve(projectPath)} -- run /wp-create first`);
    process.exit(3);
  }
  try {
    return { file, manifest: JSON.parse(readFileSync(file, 'utf8')) };
  } catch (err) {
    warn(`${MANIFEST_NAME} is not valid JSON ${jsonParseErrorLocation(err)}`);
    process.exit(1);
  }
}

function cmdValidate(projectPath) {
  const { manifest } = loadManifest(projectPath);
  const version = detectVersion(manifest);
  if (version > CURRENT_VERSION) {
    warn(`manifest_version ${version} is newer than this plugin understands (${CURRENT_VERSION}); leaving it untouched`);
    process.exit(1);
  }
  const problems = validateManifest(manifest);
  if (problems.length) {
    for (const p of problems) warn(`invalid: ${p}`);
    process.exit(1);
  }
  const claudeFile = claudeMdPath(projectPath);
  if (existsSync(claudeFile)) {
    const drift = contextDrift(readFileSync(claudeFile, 'utf8'), manifest);
    if (drift) {
      warn(`invalid: ${drift}`);
      // A malformed marker state can't be regenerated by render-context either --
      // it refuses the same way, for the same reason. Point at the real fix.
      warn(drift.startsWith('malformed wp-create markers')
        ? `fix the wp-create:begin/wp-create:end markers in ${claudeFile} by hand`
        : 'run wp-config.mjs render-context to regenerate it, or fix the manifest it came from');
      process.exit(1);
    }
  }
  if (version < CURRENT_VERSION) {
    warn(`manifest_version ${version} can migrate to ${CURRENT_VERSION}: run wp-config.mjs migrate`);
    process.exit(2);
  }
  say(`ok: ${MANIFEST_NAME} valid at version ${version}`);
}

function cmdMigrate(projectPath) {
  const { file, manifest } = loadManifest(projectPath);
  // Before detectVersion, because detectVersion reads a malformed version as "absent",
  // and absent means legacy 1 -- so `"manifest_version": "99"` would migrate a manifest
  // from a future plugin down to this one's shape. Refuse it as malformed instead.
  const badVersion = versionProblem(manifest);
  if (badVersion) {
    warn(`invalid: ${badVersion}`);
    process.exit(1);
  }
  const version = detectVersion(manifest);
  if (version > CURRENT_VERSION) {
    warn(`manifest_version ${version} is newer than this plugin understands (${CURRENT_VERSION}); leaving it untouched`);
    process.exit(1);
  }
  if (version === CURRENT_VERSION) {
    say(`ok: already at version ${CURRENT_VERSION}, nothing to migrate`);
    return;
  }
  const claudeFile = claudeMdPath(projectPath);
  const claudeMd = existsSync(claudeFile) ? readFileSync(claudeFile, 'utf8') : '';
  const { manifest: next, notes } = migrateManifest(manifest, { claudeMd });

  // Versioned on purpose: /wp-create writes .wp-create.json.bak when the user chooses
  // Overwrite, and reusing that name would destroy their pre-overwrite copy.
  copyFileSync(file, `${file}.v${version}.bak`);
  writeAtomic(file, `${JSON.stringify(next, null, 2)}\n`);
  for (const n of notes) say(n);
  say(`ok: migrated to version ${CURRENT_VERSION}`);

  // Retiring the legacy prose lines belongs to render-context, not here: writing the
  // block IS the act that takes ownership of them, and migrate is not the only caller.
  // Doing it here meant the recovery path (fix the manifest, run render-context) wrote
  // the block and left the prose live beside it.
  cmdRenderContext(projectPath);
}

function cmdRenderContext(projectPath) {
  const { manifest } = loadManifest(projectPath);
  const file = claudeMdPath(projectPath);
  // A manifest that cannot produce a COMPLETE block must not produce a partial one.
  // The block is the authoritative record every agent reads first, and a field missing
  // from the manifest renders as an empty string there -- a blank an agent cannot tell
  // from a decision. validateManifest requires every field the block renders (that is
  // what CONTEXT_FIELDS is for), but only cmdValidate used to ask it; this path wrote
  // the blanks anyway, which is how a migration could leave a project at exit 1 for
  // fields whose only record it had just retired. Same problems, same wording, same
  // exit code as validate, so the operator sees one message and fixes one thing.
  const problems = validateManifest(manifest);
  if (problems.length) {
    for (const p of problems) warn(`invalid: ${p}`);
    warn(`refusing to write a partial block to ${file}: fill the fields in above and run render-context again`);
    process.exit(1);
  }
  const current = existsSync(file) ? readFileSync(file, 'utf8') : '';
  let spliced;
  try {
    spliced = spliceContext(current, renderContext(manifest));
  } catch (err) {
    // Refuse, don't guess: spliceContext throws on a malformed marker state rather
    // than picking an append-or-replace branch that could destroy operator text.
    warn(`invalid: ${err.message}`);
    warn(`fix the wp-create:begin/wp-create:end markers in ${file} by hand`);
    process.exit(1);
  }
  // Writing the block is what takes ownership of the legacy prose decision lines, so
  // retiring them happens here rather than in migrate: any caller that writes the block
  // has to retire them, or the file asserts the old value beside the new one with
  // validate exiting 0. Marker-aware, so the block's own lines -- same labels -- are
  // untouched, and idempotent, so a second render changes nothing. One write: the
  // refusals above must leave the file exactly as they found it.
  const owned = supersedeProseDecisions(spliced, manifest);
  mkdirSync(dirname(file), { recursive: true });
  writeAtomic(file, owned);
  say(`ok: wrote the generated block in ${file}`);
  if (owned !== spliced) say(`ok: superseded the legacy decision lines in ${file}`);
}

function loadLocal(projectPath) {
  const file = join(resolve(projectPath), LOCAL_NAME);
  if (!existsSync(file)) return {};
  try {
    return JSON.parse(readFileSync(file, 'utf8'));
  } catch (err) {
    warn(`${LOCAL_NAME} is not valid JSON ${jsonParseErrorLocation(err)}`);
    process.exit(1);
  }
}

function cmdGet(projectPath, key) {
  const { manifest } = loadManifest(projectPath);
  if (Object.hasOwn(SECRETS, key)) {
    const hit = resolveSecret(key, { env: process.env, local: loadLocal(projectPath), manifest });
    if (!hit) {
      warn(`no value for ${key} in the environment, ${LOCAL_NAME} or the manifest`);
      process.exit(1);
    }
    if (hit.source === 'manifest') {
      warn(`${key} resolved from the manifest, a legacy location: move it to ${LOCAL_NAME}, which is gitignored`);
    }
    say(hit.value);
    return;
  }
  const found = getKey(manifest, key);
  if (!found.ok) {
    warn(found.secret
      ? `${key} is a secret's manifest path: read it with get ${found.secret} instead`
      : `unknown key: ${key}`);
    process.exit(1);
  }
  say(found.value);
}

function cmdValidateProfile(file) {
  const target = resolve(file);
  if (!existsSync(target)) { warn(`no profile at ${target}`); process.exit(3); }
  let profile;
  try {
    profile = JSON.parse(readFileSync(target, 'utf8'));
  } catch (err) {
    warn(`${target} is not valid JSON ${jsonParseErrorLocation(err)}`);
    process.exit(1);
  }
  const problems = validateProfile(profile);
  // `bundled` means a plugin this repository ships under plugins/<slug>/. The pure validator
  // cannot see the filesystem; this can, and a bundled slug with nothing behind it would fail
  // the build at install time instead of here.
  const pluginRoot = resolve(dirname(fileURLToPath(import.meta.url)), '..');
  for (const entry of Array.isArray(profile?.plugins) ? profile.plugins : []) {
    if (entry?.source !== 'bundled' || typeof entry.slug !== 'string') continue;
    const main = join(pluginRoot, 'plugins', entry.slug, `${entry.slug}.php`);
    if (!existsSync(main)) problems.push(`${entry.slug}: source "bundled", but plugins/${entry.slug}/${entry.slug}.php does not exist in this plugin`);
  }
  // An optional WordPress version turns this from "is the profile well-formed" into "does
  // it claim to work here". Step 4.10 passes the site's own version, so a plugin whose
  // tested range does not cover it is reported before it is installed rather than after
  // something breaks. Reported, not refused: a plugin outside its tested range usually
  // works, and blocking a build on a readme header would be worse than saying so.
  const wpVersion = process.argv[4];
  if (wpVersion) {
    for (const line of testedVerdicts(profile, wpVersion)) warn(`tested: ${line}`);
  }
  if (problems.length) {
    for (const p of problems) warn(`invalid: ${p}`);
    process.exit(1);
  }
  say(`ok: ${target} is a valid profile`);
}

// Register a site this plugin did not build. Reads the site, never changes it: the only
// files written are the manifest and the generated block in .claude/CLAUDE.md, and only
// without --dry-run. /wp-adopt runs --dry-run first, has the operator confirm the proposal,
// then runs it again with the confirmed values as flags.
//
// Every subcommand names the flags it accepts, and anything else stops the run: the old
// parser dropped whatever did not match `--name[=value]` without a word, so a typo
// (`adopt --replce`), a space instead of `=` (`--branch main`) or an uppercase name ran the
// command as if the flag had never been passed. `positionals` is how many bare arguments
// the subcommand takes before its flags (keep-inactive's plugin slug).
const SUBCOMMAND_FLAGS = {
  adopt: ['json', 'replace', 'wrapper', 'persist-wrapper', 'name', 'prefix', 'industry', 'editable', 'read-only', 'code-home', 'code-home-path', 'dry-run'],
  'code-home': ['kind', 'path'],
  'code-scope': ['repo', 'install', 'unset'],
  'env-set': ['name', 'role', 'url', 'server', 'page-cache', 'sync', 'transport', 'allow-http'],
  'git-init': ['branch', 'remote', 'dry-run', 'commit', 'message', 'push', 'yes', 'large-mb'],
  'keep-inactive': ['unset'],
  'require-origin': ['force-adopted'],
};
function parseFlags(cmd, argv, positionals = 0) {
  const allowed = SUBCOMMAND_FLAGS[cmd];
  const flags = {};
  const bad = [];
  argv.forEach((a, i) => {
    if (i < positionals && !a.startsWith('--')) return;
    const m = /^--([a-z][a-z-]*)(?:=(.*))?$/s.exec(a);
    if (!m) bad.push(a.startsWith('--') ? `malformed flag ${a}` : `unexpected argument '${a}' (flags take the form --name=value)`);
    else if (!allowed.includes(m[1])) bad.push(`unknown flag --${m[1]}`);
    else flags[m[1]] = m[2] ?? true;
  });
  if (bad.length) {
    for (const b of bad) warn(`${cmd}: ${b}`);
    warn(`${cmd} accepts: ${allowed.map((f) => '--' + f).join(' ')}`);
    warn('nothing done');
    process.exit(1);
  }
  return flags;
}

// Report what the sync tool knows and the manifest does not. Never writes: the role of an
// environment is the operator's answer, and env-set records it. Returns the proposals.
function reportEnvironments(manifest, probe, wrapper, root, out = say) {
  if (!envsyncActive(probe)) return [];
  const all = proposeEnvironments(readEnvsyncEnvironments(wrapper), manifest, root);
  const proposals = all.filter((p) => !p.skipped);
  if (all.length > proposals.length) out(`note: skipped ${all.length - proposals.length} IX WP EnvSync environment(s): unsafe value`);
  for (const p of proposals) {
    out(`note: IX WP EnvSync lists environment "${p.name}" (${p.url}) that the manifest does not: ${p.role ? `looks like role ${p.role}` : 'role unknown, ask the operator'}; record it with \`wp-config.mjs ${p.command}\``);
  }
  return proposals;
}

function cmdEnvDetect(projectPath) {
  const root = resolve(projectPath);
  const { manifest } = loadManifest(root);
  const wrapper = manifest.wp_cli?.wrapper || detectWrapper(root).wrapper;
  const probed = runProbe(wrapper);
  if (!probed.ok) { warn(`probe failed: ${probed.reason}`); process.exit(1); }
  if (!envsyncActive(probed.probe)) { say('ok: IX WP EnvSync is not active on this site, no environments to detect'); return; }
  if (!reportEnvironments(manifest, probed.probe, wrapper, root).length) say('ok: every environment IX WP EnvSync lists is already in the manifest');
}

function cmdAdopt(projectPath, flags) {
  jsonMode = Boolean(flags.json);
  const root = resolve(projectPath);
  const file = join(root, MANIFEST_NAME);
  const replacing = existsSync(file) && flags.replace;
  if (existsSync(file) && !replacing) {
    warn(`${MANIFEST_NAME} already exists at ${root}: this site is already registered -- run validate instead`);
    warn('if the manifest describes a different site (a blank scaffold the real site was restored over), run `wp-config.mjs drift` to see how, then adopt again with --replace: it keeps a timestamped backup');
    process.exit(1);
  }
  if (!isWordPressRoot(root)) {
    warn(`no WordPress install at ${root} (wp-load.php and wp-config.php): pass the WordPress root`);
    process.exit(1);
  }
  const detected = detectWrapper(root);
  const wrapper = typeof flags.wrapper === 'string' ? flags.wrapper : detected.wrapper;
  const probed = runProbe(wrapper);
  // The override runs the probe; it is written to the manifest only when it is how the site is
  // reached. A helper script in a temp directory is not, unless --persist-wrapper says so.
  const keepWrapper = flags['persist-wrapper'] || !isTransientWrapper(wrapper) ? wrapper : detected.wrapper;
  if (keepWrapper !== wrapper) {
    // The detected wrapper replaces the helper only if it reaches the site too; a site that is
    // reachable only through the helper (Docker, SSH) would otherwise get a manifest that fails.
    if (runProbe(detected.wrapper).ok) {
      warn(`note: ${wrapper.split(/\s+/)[0]} is a temp-dir helper, so the manifest keeps ${detected.wrapper} (pass --persist-wrapper to store the override)`);
    } else {
      warn(`error: ${wrapper.split(/\s+/)[0]} is a temp-dir helper and ${detected.wrapper} does not reach this site, so nothing could be stored: pass --persist-wrapper, or use a wrapper that is not a temp file`);
      process.exit(1);
    }
  }
  const { probe } = probed;
  if (probe.multisite) {
    warn('multisite installs are not supported: the code scope and the stack are per site, and this plugin audits one');
    process.exit(1);
  }
  // `--editable=` (empty value) is an empty list; a bare `--editable` or no flag keeps the proposal.
  const list = (v) => (typeof v === 'string' ? v.split(',').map((x) => x.trim()).filter(Boolean) : undefined);
  const overrides = {
    wrapper,
    name: typeof flags.name === 'string' ? flags.name : undefined,
    prefix: typeof flags.prefix === 'string' ? flags.prefix : undefined,
    industry: typeof flags.industry === 'string' ? flags.industry : undefined,
    editable: list(flags.editable),
    read_only: list(flags['read-only']),
  };
  const homeKind = flags['code-home'];
  if (homeKind !== undefined && !CODE_HOME_KINDS.includes(homeKind)) {
    warn(`--code-home must be one of ${CODE_HOME_KINDS.join(', ')}`);
    process.exit(1);
  }
  const built = buildManifest(root, probe, { ...detected, wrapper: keepWrapper }, { ...overrides, wrapper: keepWrapper });
  const { manifest, reasons, conflicts } = built;
  let { prefixSource } = built;
  // --replace over a real adoption or build keeps the operator's decisions and the audit
  // history; over a blank scaffold there is nothing to keep and it behaves as a first adoption.
  let carried = [];
  if (replacing) {
    let old = null;
    try { old = JSON.parse(readFileSync(file, 'utf8')); } catch { /* unreadable: nothing to carry */ }
    if (old && typeof old === 'object' && !isScaffoldManifest(old, root, probe.stylesheet)) {
      carried = carryOver(old, manifest, root, flags);
      if (carried.includes('plugins.intentionally_inactive')) {
        const { stack, inactive } = stackWithParked(probe, manifest.plugins.intentionally_inactive);
        manifest.stack = stack;
        if (inactive.length) manifest.stack_inactive_locally = inactive;
      }
      if (carried.includes('project.prefix')) prefixSource = 'carried over from the previous manifest';
    }
  }
  // Where the site's own code lives. Only recorded (never created: adoption does not write to
  // the site); a path that already exists joins the editable scope.
  if (homeKind !== undefined) {
    manifest.code_home = planCodeHome(homeKind, probe, root, typeof flags['code-home-path'] === 'string' ? flags['code-home-path'] : undefined);
  }
  if (manifest.code_home?.created && !manifest.code_scope.read_only.includes(manifest.code_home.path)
    && !manifest.code_scope.editable.includes(manifest.code_home.path)
    && !scopeExternal(manifest).some((e) => e.path === manifest.code_home.path)) {
    manifest.code_scope.editable.push(manifest.code_home.path);
  }
  const codeHomeNeeded = needsCodeHome(manifest);
  const problems = validateManifest(manifest);
  const envNotes = [];
  const environmentsProposed = reportEnvironments(manifest, probe, keepWrapper, root, (l) => envNotes.push(l));

  if (flags['dry-run']) {
    console.log(JSON.stringify({
      dry_run: true, manifest, reasons, prefix_source: prefixSource, conflicts, carried_over: carried, problems,
      code_home_needed: codeHomeNeeded,
      environments_proposed: environmentsProposed,
      code_home_options: codeHomeNeeded ? CODE_HOME_KINDS.map((k) => planCodeHome(k, probe, root)) : [],
    }, null, 2));
    return;
  }
  if (problems.length) {
    for (const p of problems) warn(`invalid: ${p}`);
    warn('nothing written: fix the values above with flags and run adopt again');
    process.exit(1);
  }
  let backup = null;
  if (replacing) {
    backup = backupManifest(root, file);
    say(`note: previous manifest kept at ${backup}`);
  }
  writeAtomic(file, `${JSON.stringify(manifest, null, 2)}\n`);
  say(`ok: wrote ${file} (origin: adopted)`);
  for (const c of conflicts) say(`note: ${c}`);
  for (const l of envNotes) say(l);
  if (carried.length) say(`note: kept from the previous manifest: ${carried.join(', ')}`);
  if (codeHomeNeeded) say('note: no editable code of the site\'s own: re-run adopt with --code-home=child-theme|site-plugin|mu-plugin (or `wp-config.mjs code-home`) once the operator chooses');
  cmdRenderContext(root);
  if (jsonMode) {
    console.log(JSON.stringify({
      dry_run: false, written: file, backup, manifest, conflicts, carried_over: carried, problems,
      code_home_needed: codeHomeNeeded, notes: jsonNotes,
    }, null, 2));
  }
}

// Does the registered manifest still describe the site WP-CLI is talking to? Exit 0 it does,
// 4 it does not (one line per disagreement), 1 the probe could not run. validate cannot answer
// this: a blank scaffold the real site was restored over satisfies the schema.
function cmdDrift(projectPath) {
  const root = resolve(projectPath);
  const file = join(root, MANIFEST_NAME);
  if (!existsSync(file)) { warn(`no ${MANIFEST_NAME} at ${root}`); process.exit(3); }
  let manifest;
  try { manifest = JSON.parse(readFileSync(file, 'utf8')); } catch { warn(`${MANIFEST_NAME} is not valid JSON`); process.exit(1); }
  const wrapper = manifest.wp_cli?.wrapper || detectWrapper(root).wrapper;
  const probed = runProbe(wrapper);
  if (!probed.ok) { warn(`probe failed: ${probed.reason}`); process.exit(1); }
  const lines = manifestDrift(manifest, probed.probe, root);
  reportEnvironments(manifest, probed.probe, wrapper, root);
  if (!lines.length) { say('ok: the manifest matches the site'); return; }
  for (const l of lines) say(`drift: ${l}`);
  process.exit(4);
}

// Update only what the probe measures (the active plugin list, the stack, the PHP and WordPress
// versions) and keep every operator decision. The lighter answer to plugin-list drift; a
// structural disagreement (theme directory missing, another active theme) still needs adopt --replace.
function cmdRefresh(projectPath) {
  const root = resolve(projectPath);
  const { file, manifest } = loadManifest(root);
  const wrapper = manifest.wp_cli?.wrapper || detectWrapper(root).wrapper;
  const probed = runProbe(wrapper);
  if (!probed.ok) { warn(`probe failed: ${probed.reason}`); process.exit(1); }
  const { probe } = probed;
  const structural = manifestDrift(manifest, probe, root).filter((l) => !isPluginListDrift(l));
  if (structural.length) {
    for (const l of structural) warn(`drift: ${l}`);
    warn('refresh only updates the plugin list and stack: this manifest describes another site -- run adopt with --replace');
    process.exit(1);
  }
  const { next, pruned } = refreshManifest(manifest, probe, root);
  reportEnvironments(next, probe, wrapper, root);
  const problems = validateManifest(next);
  if (problems.length) {
    for (const p of problems) warn(`invalid: ${p}`);
    warn('nothing written');
    process.exit(1);
  }
  if (JSON.stringify(next) === JSON.stringify(manifest)) {
    say(`ok: ${file} already matches the site, nothing to refresh`);
    return;
  }
  const bak = backupManifest(root, file);
  writeAtomic(file, `${JSON.stringify(next, null, 2)}\n`);
  say(`ok: refreshed plugins.installed and stack in ${file} (previous manifest kept at ${bak})`);
  if (pruned.length) say(`ok: dropped from code_scope, no longer on disk: ${pruned.join(', ')}`);
  // Same step, so the block never lists a plugin the manifest has dropped.
  cmdRenderContext(root);
}

// Record a plugin the operator keeps deactivated on purpose (a security plugin turned off on a
// local copy only). It stays in plugins.installed and in the stack, and is not drift.
// `--unset` takes it back off the list.
function cmdKeepInactive(projectPath, slug, flags) {
  const { file, manifest } = loadManifest(projectPath);
  if (!slug || !/^[a-z0-9][a-z0-9._-]*$/i.test(slug)) {
    warn('usage: wp-config.mjs keep-inactive <project-path> <plugin-slug> [--unset]');
    process.exit(1);
  }
  const next = structuredClone(manifest);
  const list = new Set(next.plugins?.intentionally_inactive ?? []);
  const installed = [...(next.plugins?.installed ?? [])];
  if (flags.unset) { list.delete(slug); } else { list.add(slug); if (!installed.some((x) => pluginSlug(x) === slug)) installed.push(slug); }
  next.plugins = { ...next.plugins, installed, intentionally_inactive: [...list] };
  // A known stack plugin kept off on purpose still owns its concern: with the slug in the
  // detection table, an adopted manifest records it in the stack (when nothing else owns that
  // concern) and lists the key in stack_inactive_locally, so an audit neither offers a second
  // plugin nor reports it as missing. `refresh` recomputes both from the probe.
  if (isAdopted(next) && next.stack) {
    for (const [key, sigs] of Object.entries(STACK_SIGNATURES)) {
      const hit = sigs.find(([s]) => s === slug);
      if (!hit) continue;
      const marked = new Set(next.stack_inactive_locally ?? []);
      if (flags.unset) { marked.delete(key); } else if (!next.stack[key] || next.stack[key] === 'none') { next.stack[key] = hit[1]; marked.add(key); } else if (next.stack[key] === hit[1]) { marked.add(key); }
      if (marked.size) next.stack_inactive_locally = [...marked]; else delete next.stack_inactive_locally;
    }
  }
  const problems = validateManifest(next);
  if (problems.length) {
    for (const p of problems) warn(`invalid: ${p}`);
    warn('nothing written');
    process.exit(1);
  }
  writeAtomic(file, `${JSON.stringify(next, null, 2)}\n`);
  say(`ok: ${slug} ${flags.unset ? 'is drift again if it differs from the site' : 'recorded as intentionally inactive'} in ${file}`);
  if (JSON.stringify(next.stack) !== JSON.stringify(manifest.stack) || JSON.stringify(next.stack_inactive_locally) !== JSON.stringify(manifest.stack_inactive_locally)) cmdRenderContext(projectPath);
}

// Place one path in a code_scope list by hand: detection cannot know that a plugin is the
// site's own code maintained in another repo (copied in by a script or a zip), so the operator
// says so. `code-scope <project> external <path> [--repo=<r>] [--install=<how>]` moves the path
// out of editable/read_only into external; `editable` and `read_only` move it the other way;
// `--unset` drops it from the list. The path must exist on disk.
function cmdCodeScope(projectPath, list, path, flags) {
  const root = resolve(projectPath);
  const lists = ['editable', 'read_only', 'external'];
  if (!lists.includes(list) || !path || path.startsWith('--')) {
    warn('usage: wp-config.mjs code-scope <project-path> <editable|read_only|external> <path-relative-to-the-WordPress-root> [--repo=<repo>] [--install=<how it reaches the site>] [--unset]');
    process.exit(1);
  }
  if ((flags.repo !== undefined || flags.install !== undefined) && list !== 'external') {
    warn('code-scope: --repo and --install belong to the external list only');
    process.exit(1);
  }
  for (const k of ['repo', 'install']) {
    if (flags[k] !== undefined && (typeof flags[k] !== 'string' || flags[k] === '')) { warn(`code-scope: --${k} needs a value`); process.exit(1); }
  }
  const { file, manifest } = loadManifest(root);
  if (!isAdopted(manifest)) { warn('code-scope applies to an adopted manifest (origin: "adopted")'); process.exit(1); }
  const next = structuredClone(manifest);
  const scope = next.code_scope ?? (next.code_scope = { editable: [], read_only: [] });
  const pathOf = (e) => (typeof e === 'string' ? e : e?.path);
  if (!flags.unset && !existsSync(join(root, path))) { warn(`code-scope: ${path} does not exist under ${root}`); process.exit(1); }
  for (const l of lists) if (Array.isArray(scope[l])) scope[l] = scope[l].filter((e) => pathOf(e) !== path);
  if (!flags.unset) {
    const entry = list === 'external' && (flags.repo || flags.install)
      ? { path, ...(flags.repo ? { repo: flags.repo } : {}), ...(flags.install ? { install: flags.install } : {}) }
      : path;
    scope[list] = [...(scope[list] ?? []), entry];
  }
  const problems = validateManifest(next);
  if (problems.length) {
    for (const p of problems) warn(`invalid: ${p}`);
    warn('nothing written');
    process.exit(1);
  }
  const bak = backupManifest(root, file);
  writeAtomic(file, `${JSON.stringify(next, null, 2)}\n`);
  say(`ok: ${path} ${flags.unset ? 'removed from code_scope' : `is now code_scope.${list}`} in ${file} (previous manifest kept at ${bak})`);
  cmdRenderContext(root);
}

// Forget a plugin that was deleted from the site: out of plugins.installed, the inactive list
// and both scope lists, and the generated block regenerated in the same step. The manifest
// is never hand-edited for this (the block then fails validate, and render-context would
// put the slug back from whatever list still held it).
function cmdRemovePlugin(projectPath, slug) {
  const { file, manifest } = loadManifest(projectPath);
  if (!slug || !/^[a-z0-9][a-z0-9._-]*$/i.test(slug)) {
    warn('usage: wp-config.mjs remove-plugin <project-path> <plugin-slug>');
    process.exit(1);
  }
  const next = structuredClone(manifest);
  const paths = [`wp-content/plugins/${slug}`, `wp-content/plugins/${slug}.php`];
  const dropped = [];
  const without = (arr, keep) => (Array.isArray(arr) ? arr.filter((x) => { const k = keep(x); if (!k) dropped.push(pluginSlug(x)); return k; }) : arr);
  if (next.plugins?.installed) next.plugins.installed = without(next.plugins.installed, (x) => pluginSlug(x) !== slug);
  if (next.plugins?.intentionally_inactive) next.plugins.intentionally_inactive = without(next.plugins.intentionally_inactive, (x) => x !== slug);
  if (next.code_scope) {
    next.code_scope.editable = without(next.code_scope.editable, (x) => !paths.includes(x));
    next.code_scope.read_only = without(next.code_scope.read_only, (x) => !paths.includes(x));
    if (Array.isArray(next.code_scope.external)) {
      next.code_scope.external = without(next.code_scope.external, (x) => !paths.includes(typeof x === 'string' ? x : x?.path));
    }
  }
  if (!dropped.length) { say(`ok: ${slug} is not in the manifest, nothing to remove`); return; }
  const problems = validateManifest(next);
  if (problems.length) {
    for (const p of problems) warn(`invalid: ${p}`);
    warn('nothing written');
    process.exit(1);
  }
  const bak = backupManifest(resolve(projectPath), file);
  writeAtomic(file, `${JSON.stringify(next, null, 2)}\n`);
  say(`ok: removed ${slug} from ${file} (${dropped.join(', ')}; previous manifest kept at ${bak})`);
  cmdRenderContext(projectPath);
}

// Record where the site's own code lives (child-theme, site-plugin or mu-plugin), or print
// the choice already recorded. Writes the manifest only; creating the theme or plugin is a
// fix-flow step with the operator's consent. For a child theme it prints the theme_mods copy
// that must run before the theme is activated.
function cmdCodeHome(projectPath, flags) {
  const root = resolve(projectPath);
  const { file, manifest } = loadManifest(root);
  if (flags.kind === undefined) {
    if (!manifest.code_home) { say('code_home: not set'); return; }
    say(`code_home: ${manifest.code_home.kind} at ${manifest.code_home.path} (${existsSync(join(root, manifest.code_home.path)) ? 'exists' : 'not created yet'})`);
    return;
  }
  if (!CODE_HOME_KINDS.includes(flags.kind)) { warn(`--kind must be one of ${CODE_HOME_KINDS.join(', ')}`); process.exit(1); }
  const wrapper = manifest.wp_cli?.wrapper || detectWrapper(root).wrapper;
  // The probe runs before the lock: it can take two minutes, four times the lock's staleness
  // window, and a writer that waited that long would break the lock as stale. Only the
  // read-modify-write below is locked, and it re-reads the manifest so a key written by
  // another writer during the probe is kept.
  const probed = runProbe(wrapper);
  if (!probed.ok) { warn(`probe failed: ${probed.reason}`); process.exit(1); }
  const next = withLock(file, () => {
    const fresh = structuredClone(loadManifest(root).manifest);
    fresh.code_home = planCodeHome(flags.kind, probed.probe, root, typeof flags.path === 'string' ? flags.path : undefined);
    const scope = fresh.code_scope ?? (fresh.code_scope = { editable: [], read_only: [] });
    if (fresh.code_home.created && !scope.editable.includes(fresh.code_home.path) && !scope.read_only.includes(fresh.code_home.path)
      && !scopeExternal(fresh).some((e) => e.path === fresh.code_home.path)) {
      scope.editable.push(fresh.code_home.path);
    }
    const problems = validateManifest(fresh);
    if (problems.length) {
      for (const p of problems) warn(`invalid: ${p}`);
      warn('nothing written');
      process.exit(1);
    }
    writeAtomic(file, `${JSON.stringify(fresh, null, 2)}\n`);
    return fresh;
  });
  say(`ok: code_home is ${next.code_home.kind} at ${next.code_home.path} (${next.code_home.created ? 'exists, in code_scope.editable' : 'not created yet'})`);
  if (next.code_home.kind === 'child-theme' && !next.code_home.created) {
    const child = basename(next.code_home.path);
    say(`step: create ${next.code_home.path} (style.css with Template: ${next.code_home.parent}, functions.php), then BEFORE activating it copy the parent's theme_mods:`);
    for (const l of themeModsSteps(next.code_home.parent, child, wrapper)) say(`  ${l}`);
    say('step: Additional CSS and widget assignments are per theme as well; compare them after the switch');
  }
  cmdRenderContext(root);
}

// Set one dotted key in the manifest: `set <project> <key> <value>`. The value is parsed as
// JSON when it parses (numbers, booleans, objects, arrays) and kept as a string otherwise.
// The read-modify-write runs under a lock and the manifest is validated before it is
// written, so a parallel builder or wp-research can neither lose a key nor leave a manifest
// the gate would refuse. Secret paths and prototype keys are refused.
function cmdSet(projectPath, key, raw) {
  const parts = key.split('.');
  if (parts.some((k) => !k || k === '__proto__' || k === 'constructor' || k === 'prototype')) {
    warn(`invalid key: ${key}`);
    process.exit(1);
  }
  if (Object.keys(SECRETS).some((n) => key === SECRETS[n].manifestPath || key.startsWith(`${SECRETS[n].manifestPath}.`))) {
    warn(`refusing to set ${key}: secrets live in the environment or ${LOCAL_NAME}, not the manifest`);
    process.exit(1);
  }
  // `-` reads the value from stdin, so a heredoc carries JSON that contains apostrophes or quotes.
  let fromStdin = false;
  if (raw === '-') {
    fromStdin = true;
    try { raw = readFileSync(0, 'utf8').trim(); } catch { raw = ''; }
    if (!raw) { warn('refusing to set: stdin was empty'); process.exit(1); }
  }
  let value = raw;
  try { value = JSON.parse(raw); } catch (err) {
    // A value that looks like JSON but does not parse is a broken argument (an unescaped quote
    // split it, a truncation), never a string the caller meant to store.
    // Stdin is always a JSON document, and a value opening with a quote is a JSON string cut short.
    if (fromStdin || /^\s*[{["]/.test(raw)) {
      warn(`refusing to set ${key}: the value is not valid JSON (${err.message}); ${fromStdin
        ? 'send strict JSON on stdin: the bare object, no `"key":` wrapper, no comments'
        : 'pass it on stdin with `-`'}`);
      process.exit(1);
    }
  }
  const file = join(resolve(projectPath), MANIFEST_NAME);
  if (!existsSync(file)) { warn(`no ${MANIFEST_NAME} at ${resolve(projectPath)} -- run /wp-create first`); process.exit(3); }
  // process.exit() inside the lock would skip withLock's finally and orphan the lock, so the
  // callback only returns what went wrong (including an unreadable manifest); the exit happens after the lock is released.
  const outcome = withLock(file, () => {
    let manifest;
    try { manifest = JSON.parse(readFileSync(file, 'utf8')); } catch (err) {
      return { fatal: `${MANIFEST_NAME} is not valid JSON ${jsonParseErrorLocation(err)}`, found: [] };
    }
    const secretAt = (m, path) => path.split('.').reduce((a, k) => (a !== null && typeof a === 'object' && Object.hasOwn(a, k) ? a[k] : undefined), m);
    const before = Object.values(SECRETS).map((sp) => JSON.stringify(secretAt(manifest, sp.manifestPath)));
    let o = manifest;
    for (const k of parts.slice(0, -1)) {
      if (!Object.hasOwn(o, k) || o[k] === null || typeof o[k] !== 'object' || Array.isArray(o[k])) {
        if (Object.hasOwn(o, k)) warn(`note: replacing existing non-object value at ${k}`);
        o[k] = {};
      }
      o = o[k];
    }
    // The value went through JSON.parse, so `28001` or `2026` became a number and `true` a
    // boolean. Say so when that changes what the key held, so a string the caller meant
    // literally is not stored as another type without a word. The parse itself stays: the
    // other callers pass objects and lists through it.
    const lastKey = parts[parts.length - 1];
    if (Object.hasOwn(o, lastKey)) {
      const kind = (v) => (v === null ? 'null' : Array.isArray(v) ? 'array' : typeof v);
      if (kind(o[lastKey]) !== kind(value)) {
        warn(`note: ${key} was a ${kind(o[lastKey])} and is now a ${kind(value)} (the value is parsed as JSON; pass '"${raw}"' to store the string)`);
      }
    }
    o[lastKey] = value;
    // A parent key (`database`, `wordpress`) can carry a secret as a child of the value.
    const leaked = Object.values(SECRETS).find((sp, i) => {
      const now = secretAt(manifest, sp.manifestPath);
      return now !== undefined && JSON.stringify(now) !== before[i];
    });
    if (leaked) return { fatal: `refusing to set ${key}: it would write ${leaked.manifestPath}; secrets live in the environment or ${LOCAL_NAME}, not the manifest`, found: [] };
    const found = validateManifest(manifest);
    if (!found.length) writeAtomic(file, `${JSON.stringify(manifest, null, 2)}\n`);
    return { found };
  });
  if (outcome.fatal) { warn(outcome.fatal); process.exit(1); }
  const problems = outcome.found;
  if (problems.length) {
    for (const p of problems) warn(`invalid: ${p}`);
    warn('nothing written');
    process.exit(1);
  }
  say(`ok: set ${key} in ${file}`);
}

// The guard every builder (/wp-init, /wp-section, /wp-seed, ...) runs first. They assume a starter
// theme, and an adopted site has a third-party one: left alone they overwrite it or generate a
// theme that does not belong. Exit 0 the site is created (or has no manifest: validate owns that
// case), or --force-adopted was passed; 5 it is adopted and the builder stops; 1 the manifest is
// not valid JSON.
function cmdRequireOrigin(projectPath, flags) {
  const file = join(resolve(projectPath), MANIFEST_NAME);
  if (!existsSync(file)) return;
  let manifest;
  try { manifest = JSON.parse(readFileSync(file, 'utf8')); } catch (err) {
    warn(`${MANIFEST_NAME} is not valid JSON ${jsonParseErrorLocation(err)}`);
    process.exit(1);
  }
  if (!isAdopted(manifest)) return;
  if (flags['force-adopted']) {
    say('note: adopted site, continuing because --force-adopted was passed; the builder will write into a theme this plugin did not create');
    return;
  }
  warn('adopted site with a third-party theme: use /wp-audit, /wp-debug or /wp-update (--force-adopted overrides this on purpose)');
  process.exit(5);
}

// Which TOOL_STATE_PATHS would git commit? Prints one `missing:` line per unignored entry.
// Exit 0 nothing missing (or the root is not in a git work tree), 4 entries missing,
// 1 the root does not exist, or git cannot read the repository. Never edits .gitignore: the caller asks first.
function cmdGitignoreCheck(projectPath) {
  const root = resolve(projectPath);
  if (!existsSync(root)) { warn(`no such directory: ${root}`); process.exit(1); }
  const git = (args) => spawnSync('git', ['-C', root, ...args], { encoding: 'utf8', env: { ...process.env, LC_ALL: 'C' } });
  const inside = git(['rev-parse', '--is-inside-work-tree']);
  if (inside.error || inside.status === null) {
    warn(`git unavailable; cannot check tool state ignores: ${inside.error?.message ?? 'git did not exit'}`);
    process.exit(1);
  }
  // A repository git refuses to read (another owner, a broken .git) is not the same as none.
  if (inside.status !== 0 && (existsSync(join(root, '.git')) || !/not a git repository/.test(inside.stderr))) {
    warn(`git cannot read this repository; tool state ignores not checked: ${inside.stderr.split('\n')[0]}`);
    process.exit(1);
  }
  if (inside.status !== 0) {
    say('ok: not a git work tree, nothing to ignore');
    return;
  }
  const missing = [];
  for (const e of TOOL_STATE_PATHS) {
    if (e.when && !existsSync(join(root, e.when))) continue;
    const ignored = git(['check-ignore', '-q', '--', e.probe]);
    if (ignored.error || ignored.status === null) {
      warn(`git unavailable; cannot check tool state ignores: ${ignored.error?.message ?? 'git did not exit'}`);
      process.exit(1);
    }
    if (ignored.status !== 0) missing.push(e);
  }
  if (!missing.length) { say('ok: every tool state path is ignored'); return; }
  for (const e of missing) say(`missing: ${e.rule}  # ${e.why}`);
  process.exit(4);
}

// What a killed writer leaves beside the manifest. The ages are the ones withLock and
// sweepOrphans use to call a file dead, so a write in progress is never reported.
function manifestLeftovers(root) {
  const lock = `${MANIFEST_NAME}.lock`;
  const maxAge = (n) => {
    if (n === lock) return 30000;
    return n.startsWith(`${lock}.stale.`) || (n.startsWith(`${MANIFEST_NAME}.`) && n.endsWith('.tmp')) ? 60000 : null;
  };
  return readdirSync(root).filter((n) => {
    const max = maxAge(n);
    if (max === null) return false;
    try { return Date.now() - statSync(join(root, n)).mtimeMs > max; } catch { return false; /* its owner finished */ }
  });
}

// Every read-only check in one call: the manifest, the generated block of .claude/CLAUDE.md,
// drift against the site, tool state git would commit, and files a killed writer left. Writes
// nothing and repairs nothing: each row that is not `ok` names the command that does. One failing
// row never hides the next. Exit: 3 no manifest, else 1 something is invalid or could not be
// checked, else 4 something needs attention, else 2 only a migration is pending, else 0.
function cmdDoctor(projectPath) {
  const root = resolve(projectPath);
  if (!existsSync(root) || !statSync(root).isDirectory()) { warn(`no such directory: ${root}`); process.exit(1); }
  const codes = new Set();
  const row = (code, name, text, fix) => {
    codes.add(code);
    say(`${({ 0: 'ok', 1: 'FAIL', 2: 'warn', 3: 'FAIL', 4: 'warn' })[code].padEnd(4)}  ${name.padEnd(9)}  ${text}`);
    if (fix) say(`                 fix: ${fix}`);
  };
  // `drift` and `gitignore-check` end the process with their answer, so each runs as itself.
  const self = (sub) => {
    const r = spawnSync(process.execPath, [fileURLToPath(import.meta.url), sub, root], { encoding: 'utf8' });
    const lines = (text) => (text ?? '').split('\n').filter(Boolean);
    return { code: r.status, out: lines(r.stdout), err: lines(r.stderr) };
  };
  const notRun = (r) => r.err[0] ?? `it ended with ${r.code ?? 'a signal'}`;

  const file = join(root, MANIFEST_NAME);
  let manifest;
  if (!existsSync(file)) row(3, 'manifest', `no ${MANIFEST_NAME}`, '/wp-create for a new site, /wp-adopt for an existing one');
  else {
    try { manifest = JSON.parse(readFileSync(file, 'utf8')); } catch (err) {
      row(1, 'manifest', `not valid JSON ${jsonParseErrorLocation(err)}`, 'correct it by hand');
    }
  }
  let usable = false;
  // `null` or `0` parses too, and validateManifest is what refuses it.
  if (manifest !== undefined) {
    const version = detectVersion(manifest);
    const problems = version > CURRENT_VERSION
      ? [`manifest_version ${version} is newer than this plugin understands (${CURRENT_VERSION}): update the plugin`]
      : validateManifest(manifest);
    for (const p of problems) row(1, 'manifest', p);
    usable = !problems.length;
    if (usable && version < CURRENT_VERSION) row(2, 'manifest', `valid at version ${version}, ${CURRENT_VERSION} is current`, 'wp-config.mjs migrate');
    else if (usable) row(0, 'manifest', `valid at version ${version}`);
  }

  if (!usable) say('skip  context    needs a valid manifest');
  else {
    // Read rather than existsSync, which also answers false for a directory it may not enter.
    let text = '';
    let failed = null;
    try { text = readFileSync(claudeMdPath(root), 'utf8'); } catch (err) { failed = err.code; }
    const off = failed ? null : contextDrift(text, manifest);
    if (failed === 'ENOENT') row(0, 'context', 'no .claude/CLAUDE.md, so no generated block to compare');
    else if (failed) row(1, 'context', `not checked: .claude/CLAUDE.md is unreadable (${failed})`);
    else if (!off) row(0, 'context', 'the generated block matches the manifest');
    else if (off.startsWith('malformed wp-create markers')) row(1, 'context', off, 'correct the markers in .claude/CLAUDE.md by hand');
    else row(1, 'context', off, 'wp-config.mjs render-context, or correct the manifest it came from');
  }

  if (!usable) say('skip  drift      needs a valid manifest');
  else {
    const r = self('drift');
    const off = r.out.filter((l) => l.startsWith('drift: ')).map((l) => l.slice(7));
    if (r.code === 0) row(0, 'drift', 'the manifest matches the site');
    else if (r.code === 4 && off.length) {
      for (const l of off) row(4, 'drift', l, isPluginListDrift(l) ? 'wp-config.mjs refresh' : 'correct the manifest or the site; for a site restored over this one, /wp-adopt --replace');
    } else row(1, 'drift', `not checked: ${notRun(r)}`);
  }

  const ignores = self('gitignore-check');
  const missing = ignores.out.filter((l) => l.startsWith('missing: ')).map((l) => l.slice(9));
  if (ignores.code === 0) row(0, 'gitignore', ignores.out[0].replace(/^ok: /, ''));
  else if (ignores.code === 4 && missing.length) row(4, 'gitignore', `not ignored, so git would commit them: ${missing.map((l) => l.split('  # ')[0]).join(' ')}`, 'add those rules to .gitignore');
  else row(1, 'gitignore', `not checked: ${notRun(ignores)}`);

  let left = [];
  let listed = true;
  try { left = manifestLeftovers(root); } catch (err) { listed = false; row(1, 'locks', `not checked: the directory is unreadable (${err.code})`); }
  if (listed && !left.length) row(0, 'locks', 'nothing left by a killed writer');
  for (const n of left) row(4, 'locks', `${n} was left by a writer that died`, 'the next write to the manifest removes it');

  process.exit([3, 1, 4, 2].find((c) => codes.has(c)) ?? 0);
}

// Register one named remote environment. Read-only toward the site: it only edits the manifest.
// No token flag exists on purpose; the token goes in the gitignored local file by hand.
function cmdEnvSet(projectPath, flags) {
  const { file, manifest } = loadManifest(projectPath);
  const name = flags.name;
  if (typeof name !== 'string' || !/^[a-z0-9][a-z0-9_-]*$/i.test(name)) {
    warn('usage: wp-config.mjs env-set <project-path> --name=<env> --role=local|staging|prod --url=<url> [--server=nginx|apache|litespeed|caddy|unknown] [--page-cache=<name>] [--sync=envsync --transport=http|https [--allow-http]]');
    process.exit(1);
  }
  if (flags.sync !== undefined && flags.transport !== 'http' && flags.transport !== 'https') {
    warn('--sync requires --transport=http|https');
    process.exit(1);
  }
  if (flags.sync !== undefined && flags.transport === 'http' && !flags['allow-http']) {
    warn('--transport=http requires --allow-http');
    process.exit(1);
  }
  if (typeof flags.role !== 'string' || !['local', 'staging', 'prod'].includes(flags.role)) {
    warn('--role is required and must be one of local, staging, prod');
    process.exit(1);
  }
  if (typeof flags.url !== 'string' || !/^https?:\/\/[^\s/]+/.test(flags.url)) {
    warn('--url is required and must be an http(s) URL');
    process.exit(1);
  }
  if (/^https?:\/\/[^/\s]*@/i.test(flags.url) || /[?#]/.test(flags.url)) {
    warn('--url must not carry credentials, a query or a fragment (user:pass@host, ?token=): the manifest is committed');
    process.exit(1);
  }
  const env = { role: flags.role, url: flags.url };
  if (flags.server !== undefined) env.server = flags.server;
  if (flags['page-cache'] !== undefined) env.page_cache = flags['page-cache'];
  if (flags.sync !== undefined) {
    env.sync = { tool: flags.sync, transport: flags.transport };
    if (flags['allow-http']) env.sync.allow_http = true;
  }
  const next = structuredClone(manifest);
  next.environments = { ...(next.environments ?? {}), [name]: env };
  const problems = validateManifest(next);
  if (problems.length) {
    for (const p of problems) warn(`invalid: ${p}`);
    warn('nothing written');
    process.exit(1);
  }
  writeAtomic(file, `${JSON.stringify(next, null, 2)}\n`);
  say(`ok: environments.${name} (${env.role}) written to ${file}`);
}

// ---- git-init: put an adopted site's whole root under git, in place --------------------------
// Opt-in team convention (core included). Phases, each its own invocation so the operator
// confirms between them: plan (--dry-run, changes nothing) -> init (writes .gitignore, git init,
// remote add, prints the summary, stages nothing) -> --commit -> --push --yes.
// Only the named branch is ever created or pushed.
// A URL's userinfo (`user:token@`) never reaches the output; git keeps the real value in .git/config.
// Greedy up to the last `@` before the first `/`: a password with a raw `@` stays hidden whole.
const maskUrl = (u) => String(u).replace(/^([a-z][a-z0-9+.-]*:\/\/)[^/\s]*@/i, '$1***@');

const SECRET_FILE = /(^|\/)(wp-config[^/]*|\.env(\..*)?|\.htpasswd|id_rsa[^/]*|[^/]*\.(pem|key|p12|pfx)|credentials[^/]*\.json)$/i;

function gitIgnoreMerge(root, existing) {
  const pluginRoot = resolve(dirname(fileURLToPath(import.meta.url)), '..');
  const tpl = readFileSync(join(pluginRoot, 'templates', 'git', 'wordpress.gitignore'), 'utf8').split('\n');
  const toolRules = TOOL_STATE_PATHS.filter((e) => !e.when || existsSync(join(root, e.when))).map((e) => e.rule);
  const have = new Set(existing.split('\n').map((l) => l.trim()).filter(Boolean));
  const out = [];
  let pending = [];
  const emit = (line) => { if (!have.has(line)) { out.push(...pending, line); have.add(line); } pending = []; };
  for (const raw of tpl) {
    const line = raw.trim();
    if (!line) { pending = []; continue; }
    if (line.startsWith('#')) { pending.push(line); continue; }
    emit(line);
  }
  pending = ['# claude-wp-builder working state'];
  for (const r of toolRules) emit(r);
  return out;
}

function cmdGitInit(projectPath, flags) {
  const root = resolve(projectPath);
  if (!existsSync(root)) { warn(`no such directory: ${root}`); process.exit(1); }
  const git = (args, opts = {}) => spawnSync('git', ['-C', root, ...args], { encoding: 'utf8', ...opts });
  const branch = flags.branch;
  if (typeof branch !== 'string' || !/^[A-Za-z0-9][A-Za-z0-9._/-]*$/.test(branch) || git(['check-ref-format', '--branch', branch]).status !== 0) {
    warn('usage: wp-config.mjs git-init <project-path> --branch=<name> --remote=<url> [--dry-run | --commit [--message=<m>] | --push --yes]');
    warn('--branch is required: the one branch the team pushes. No second branch is created or pushed.');
    process.exit(1);
  }
  const top = git(['rev-parse', '--show-toplevel']);
  const isRepo = top.status === 0;

  if (flags.commit || flags.push) {
    if (!isRepo || realpathSync(top.stdout.trim()) !== realpathSync(root)) { warn('refused: the root is not a git repository of its own; run git-init first'); process.exit(1); }
    const cur = git(['symbolic-ref', '--short', 'HEAD']).stdout.trim();
    if (cur !== branch) { warn(`refused: HEAD is ${cur || 'detached'}, not ${branch}`); process.exit(1); }
    // Only a repo this command created: same origin as --remote, and (for --commit) no history yet.
    if (git(['remote', 'get-url', 'origin']).stdout.trim() !== flags.remote) { warn('refused: origin does not match --remote'); process.exit(1); }
    if (flags.commit && git(['rev-parse', '--verify', '-q', 'HEAD']).status === 0) { warn('refused: the repository already has commits; git-init only makes the initial import'); process.exit(1); }
  }
  if (flags.commit) {
    const added = git(['add', '-A']);
    if (added.status !== 0) { git(['reset', '-q']); warn(added.stderr || 'git add failed'); process.exit(1); }
    const staged = git(['diff', '--cached', '--name-only', '-z']).stdout.split('\0').filter(Boolean);
    const bad = staged.filter((f) => SECRET_FILE.test(f));
    // Mode 160000: a nested repository (a plugin cloned with its own .git) staged as an empty gitlink.
    const links = git(['diff', '--cached', '--raw', '-z']).stdout.split('\0').filter((x) => x.startsWith(':160000') || x.includes(' 160000 ')).length;
    if (bad.length || links) {
      git(['reset', '-q']);
      for (const f of bad) warn(`refused: ${f} looks like a secret; add it to .gitignore and run again`);
      if (links) warn(`refused: ${links} nested repositor${links === 1 ? 'y' : 'ies'} (own .git) would be committed as empty gitlinks; ignore them or remove their .git`);
      process.exit(1);
    }
    if (!staged.length) { warn('refused: nothing to commit'); process.exit(1); }
    const msg = typeof flags.message === 'string' ? flags.message : 'chore: initial import of site';
    const r = git(['commit', '-q', '-m', msg]);
    if (r.status !== 0) { warn(r.stderr || 'git commit failed'); process.exit(1); }
    say(`ok: committed ${staged.length} files on ${branch} (${git(['rev-parse', '--short', 'HEAD']).stdout.trim()}). Nothing is pushed.`);
    say(`next: after an explicit yes, run: wp-config.mjs git-init ${root} --branch=${branch} --remote=<url> --push --yes`);
    return;
  }
  if (flags.push) {
    const remote = git(['remote', 'get-url', 'origin']).stdout.trim();
    const cmd = `git -C ${root} push -u origin refs/heads/${branch}:refs/heads/${branch}`;
    say(`push command: ${cmd}`);
    say(`remote: ${maskUrl(remote)}`);
    if (!flags.yes) { warn('refused: pass --yes only after the operator confirmed this exact command'); process.exit(1); }
    const r = git(['push', '-u', 'origin', `refs/heads/${branch}:refs/heads/${branch}`], { stdio: 'inherit' });
    if (r.status !== 0) process.exit(1);
    say(`ok: pushed ${branch} only`);
    return;
  }

  const remote = flags.remote;
  if (typeof remote !== 'string' || !remote || remote.startsWith('-') || /\s/.test(remote)) {
    warn('--remote=<url> is required (no whitespace, not starting with -)');
    process.exit(1);
  }
  if (isRepo || existsSync(join(root, '.git'))) {
    warn(`refused: ${root} is already a git repository or inside one (${isRepo ? top.stdout.trim() : '.git exists'}); git-init never touches an existing repo`);
    process.exit(1);
  }
  const igFile = join(root, '.gitignore');
  const existing = existsSync(igFile) ? readFileSync(igFile, 'utf8') : '';
  const add = gitIgnoreMerge(root, existing);
  say(`plan: git init -b ${branch}; origin = ${maskUrl(remote)}; only ${branch} will ever be pushed`);
  say(`plan: .gitignore ${existing ? 'gains' : 'is created with'} ${add.filter((l) => !l.startsWith('#')).length} rules`);
  if (flags['dry-run']) { for (const l of add) say(`  + ${l}`); say('dry run: nothing written'); return; }

  writeFileSync(igFile, existing + (existing && !existing.endsWith('\n') ? '\n' : '') + (existing && add.length ? '\n' : '') + add.join('\n') + (add.length ? '\n' : ''));
  for (const args of [['init', '-q', '-b', branch], ['remote', 'add', 'origin', remote]]) {
    const r = git(args);
    if (r.status !== 0) { warn(r.stderr || `git ${args[0]} failed`); process.exit(1); }
  }
  const files = git(['ls-files', '-o', '--exclude-standard', '-z']).stdout.split('\0').filter(Boolean);
  const limit = (Number(flags['large-mb']) || 5) * 1024 * 1024;
  const dirs = new Map();
  const large = [];
  const secrets = [];
  for (const f of files) {
    const d = f.includes('/') ? `${f.split('/')[0]}/` : '(root files)';
    dirs.set(d, (dirs.get(d) ?? 0) + 1);
    let size = 0;
    try { size = statSync(join(root, f)).size; } catch { /* vanished */ }
    if (size > limit) large.push([f, size]);
    if (SECRET_FILE.test(f)) secrets.push(f);
  }
  say(`summary: ${files.length} files would be committed on ${branch}`);
  for (const [d, n] of [...dirs].sort((a, b) => b[1] - a[1])) say(`  ${String(n).padStart(7)}  ${d}`);
  large.sort((a, b) => b[1] - a[1]);
  say(`large files (> ${limit / 1048576} MB): ${large.length || 'none'}`);
  for (const [f, s] of large.slice(0, 20)) say(`  ${(s / 1048576).toFixed(1)} MB  ${f}`);
  say(`secret-looking files: ${secrets.length || 'none'}`);
  for (const f of secrets) say(`  SECRET? ${f}`);
  say('stop: nothing is staged or committed. Show this to the operator; on yes run --commit.');
  if (secrets.length) process.exit(4);
}

const [cmd, target] = process.argv.slice(2);
if (cmd === 'validate' && target) cmdValidate(target);
else if (cmd === 'migrate' && target) locked(target, () => cmdMigrate(target));
else if (cmd === 'render-context' && target) cmdRenderContext(target);
else if (cmd === 'get' && target && process.argv[4]) cmdGet(target, process.argv[4]);
else if (cmd === 'validate-profile' && target) cmdValidateProfile(target);
else if (cmd === 'drift' && target) cmdDrift(target);
else if (cmd === 'refresh' && target) cmdRefresh(target);
else if (cmd === 'env-detect' && target) cmdEnvDetect(target);
// Flags are parsed before locked(): a malformed flag is a usage error (exit 1) whether or not
// the project has a manifest yet.
else if (cmd === 'keep-inactive' && target) {
  const kiFlags = parseFlags(cmd, process.argv.slice(4), 1);
  locked(target, () => cmdKeepInactive(target, process.argv[4] && !process.argv[4].startsWith('--') ? process.argv[4] : undefined, kiFlags));
}
else if (cmd === 'remove-plugin' && target) locked(target, () => cmdRemovePlugin(target, process.argv[4]));
else if (cmd === 'code-scope' && target) {
  const csFlags = parseFlags(cmd, process.argv.slice(4), 2);
  locked(target, () => cmdCodeScope(target, process.argv[4], process.argv[5], csFlags));
}
else if (cmd === 'code-home' && target) cmdCodeHome(target, parseFlags(cmd, process.argv.slice(4)));
else if (cmd === 'set' && process.argv.length > 6) { warn('set takes exactly <project> <key> <value>; quote the value or pass it on stdin with `-`'); process.exit(1); }
else if (cmd === 'set' && target && process.argv[4] && process.argv[5] !== undefined) cmdSet(target, process.argv[4], process.argv[5]);
else if (cmd === 'require-origin' && target) cmdRequireOrigin(target, parseFlags(cmd, process.argv.slice(4)));
else if (cmd === 'gitignore-check' && target) cmdGitignoreCheck(target);
else if (cmd === 'doctor' && target) cmdDoctor(target);
else if (cmd === 'git-init' && target) cmdGitInit(target, parseFlags(cmd, process.argv.slice(4)));
else if (cmd === 'env-set' && target) {
  const envFlags = parseFlags(cmd, process.argv.slice(4));
  locked(target, () => cmdEnvSet(target, envFlags));
}
else if (cmd === 'adopt' && target) cmdAdopt(target, parseFlags(cmd, process.argv.slice(4)));
else {
  warn('usage: wp-config.mjs <validate|migrate|render-context|get|set|validate-profile|adopt|drift|refresh|keep-inactive|remove-plugin|code-home|code-scope|env-detect|gitignore-check|doctor|git-init|env-set|require-origin> <project-path> [key [value]|wp-version|adopt flags]');
  process.exit(1);
}
