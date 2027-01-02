#!/usr/bin/env node
/**
 * deploy.mjs: the gate and the record of a push to staging or production (/wp-deploy).
 *
 * Why: a clone is made safe by changing its own database and files. /wp-clone turns indexing
 * off, switches the payment gateways off and adds a must-use plugin that captures all mail;
 * /wp-anonymize replaces the customers. EnvSync cannot tell those changes from the operator's
 * work, and "production wins" protects a row only when production changed it too. Measured
 * between two stores: one ordinary `push` from an isolated clone left the other site out of the
 * search engines, with Stripe off, its mail captured and a customer renamed.
 *
 * Usage:
 *   deploy.mjs check <project-path> --env <name> [--plan <plan.json>] [--allow-off <slug,slug>]
 *   deploy.mjs open  <project-path> --env <name>
 *   deploy.mjs push  <project-path> --env <name> --plan <plan.json> --dir <dir> --confirm <host>
 *                    [--allow-off <slug,slug>] [--first]
 *   deploy.mjs close --dir <dir> --result ok|regression|rolled-back|aborted
 *
 * check writes nothing. It prints `pass|warn|fail <id>: detail` lines and ends in
 * `deploy: ready` or `deploy: blocked, N failed`:
 *   target     the environment is in the manifest, with role staging or prod
 *   source     this site is a development host, and not the target itself
 *   git        no uncommitted change in a tracked file (untracked files are a warning), in every
 *              repository the deploy ships from: the site's, the theme's and the parent theme's
 *   staging    production only: this commit was deployed to staging with result ok (a warning)
 *   clone      isolation marks on this site; they block only when the plan carries them
 * and, with --plan (the file `wp envsync diff` names in its `plan saved:` line):
 *   plan       readable, for this environment and this URL, and neither a mirror nor a table drop
 *   fresh      first deploy only: EnvSync counts at most 5 posts there. `first_deploy` in a plan
 *              says only that this site has no baseline, which a live store can lack too
 *   isolation  the mail-capture must-use plugin, or its log, is not in it
 *   customers  no database rows travel from a site that holds anonymized customers
 *   settings   no indexing, coming-soon, maintenance, Turnstile or payment option in it
 *   plugins    no plugin is turned off unless --allow-off names it
 *
 * open creates ~/.wp-deploys/<slug>-<UTC>-<env>/ (WP_DEPLOY_DIR overrides the parent), mode 700,
 * with deploy.json, and prints the folder: the canary snapshots go there too.
 * push runs check again, refuses unless --confirm is exactly the target's host, applies that plan
 * with `wp envsync push`, and records the job id. --first adds --force, and only on a plan that
 * EnvSync marks as a first deploy. close records how it ended, once (a regression may still become
 * rolled-back); staging counts for production only with result ok.
 *
 * Exit (COMMON): 0 ready, opened, pushed or closed; 1 blocked, refused, or the push failed;
 * 2 could not measure (WP-CLI did not answer, the plan is unreadable or of an unknown format);
 * 3 crash; 64 usage.
 */
import './lib/stdio-blocking.mjs';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, readFileSync, readdirSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { basename, dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

// Node exits 1 on an uncaught error, which here would read as `blocked`.
process.on('uncaughtException', (e) => { process.stderr.write(`deploy: ${e?.stack ?? e}\n`); process.exit(3); });

const HERE = dirname(fileURLToPath(import.meta.url));
const USAGE = `usage: deploy.mjs check <project-path> --env <name> [--plan <plan.json>] [--allow-off <slug,slug>]
       deploy.mjs open  <project-path> --env <name>
       deploy.mjs push  <project-path> --env <name> --plan <plan.json> --dir <dir> --confirm <host> [--allow-off <slug,slug>] [--first]
       deploy.mjs close --dir <dir> --result ok|regression|rolled-back|aborted`;
// EnvSync's own line between a fresh install and a site (`status` recommends a first deploy up to it).
const FRESH_POSTS = 5;
const RESULTS = ['ok', 'regression', 'rolled-back', 'aborted'];
const ISOLATION = 'mu-plugins/00-clone-isolation.php';
const ISOLATION_LOG = 'clone-mail.log';

// Read-only, PHP 7.4. Options come with their id because an EnvSync plan names rows by primary key.
// A payment option is any woocommerce_*_settings array with an `enabled` key that is not an email:
// the gateway's plugin may be inactive here, so WooCommerce's own gateway list would miss it.
const PROBE = `
global $wpdb;
$opts = array(); $mail = array();
if ( function_exists( 'WC' ) && WC() && method_exists( WC(), 'mailer' ) ) {
	foreach ( WC()->mailer()->get_emails() as $e ) { $mail[] = 'woocommerce_' . $e->id . '_settings'; }
}
$like = array( 'blog_public', 'woocommerce_coming_soon', 'woocommerce_store_pages_only', 'cfturnstile_key', 'cfturnstile_secret', 'woocommerce-ppcp-settings' );
foreach ( $wpdb->get_results( "SELECT option_id, option_name, option_value FROM {$wpdb->options}" ) as $r ) {
	$n = $r->option_name; $kind = '';
	if ( in_array( $n, $like, true ) || preg_match( '/^[a-z0-9_]+_maintenance$/', $n ) ) { $kind = 'state'; }
	elseif ( preg_match( '/^woocommerce_.+_settings$/', $n ) && ! in_array( $n, $mail, true ) && ! in_array( $n, array( 'woocommerce_bacs_settings', 'woocommerce_cheque_settings' ), true ) ) {
		$v = maybe_unserialize( $r->option_value );
		if ( is_array( $v ) && array_key_exists( 'enabled', $v ) ) { $kind = 'payment'; }
	}
	if ( $kind ) { $opts[ (string) $r->option_id ] = array( $n, $kind ); }
}
$anon = 0; $dom = '%@example.invalid';
$anon += (int) $wpdb->get_var( $wpdb->prepare( "SELECT COUNT(*) FROM {$wpdb->users} WHERE user_email LIKE %s", 'customer' . $dom ) );
$anon += (int) $wpdb->get_var( $wpdb->prepare( "SELECT COUNT(*) FROM {$wpdb->comments} WHERE comment_author_email LIKE %s", '%' . $dom ) );
$anon += (int) $wpdb->get_var( $wpdb->prepare( "SELECT COUNT(*) FROM {$wpdb->postmeta} WHERE meta_key = '_billing_email' AND meta_value LIKE %s", $dom ) );
$hpos = $wpdb->prefix . 'wc_orders';
if ( $wpdb->get_var( $wpdb->prepare( 'SHOW TABLES LIKE %s', $wpdb->esc_like( $hpos ) ) ) === $hpos ) {
	$anon += (int) $wpdb->get_var( $wpdb->prepare( "SELECT COUNT(*) FROM {$hpos} WHERE billing_email LIKE %s", $dom ) );
}
echo "\\nDEPLOY_PROBE:" . wp_json_encode( array(
	'home' => home_url(), 'options_table' => $wpdb->options, 'options' => (object) $opts, 'anonymized' => $anon,
	'public' => (string) get_option( 'blog_public' ), 'isolated' => file_exists( WPMU_PLUGIN_DIR . '/00-clone-isolation.php' ),
	'theme' => get_stylesheet_directory(), 'template' => get_template_directory(),
) ) . "\\n";
`;

function usage(msg) {
  process.stderr.write(`${msg ? `deploy: ${msg}\n` : ''}${USAGE}\n`);
  process.exit(64);
}
function refuse(msg) {
  process.stdout.write(`refused: ${msg}\n`);
  process.exit(1);
}
function unmeasured(msg) {
  process.stdout.write(`unmeasured: ${msg}\n`);
  process.exit(2);
}

const FLAGS = {
  check: ['--env', '--plan', '--allow-off'],
  open: ['--env'],
  push: ['--env', '--plan', '--allow-off', '--dir', '--confirm', '--first'],
  close: ['--dir', '--result'],
};
const [mode, ...rest] = process.argv.slice(2);
if (mode === '--help' || mode === '-h') { process.stdout.write(`${USAGE}\n`); process.exit(0); }
if (!Object.hasOwn(FLAGS, mode ?? '')) usage(mode ? `unknown command ${mode}` : '');
const o = {};
let project = '';
for (let i = 0; i < rest.length; i++) {
  const a = rest[i];
  if (a.startsWith('--')) {
    if (!FLAGS[mode].includes(a)) usage(`${mode} takes no ${a}`);
    if (a === '--first') { o.first = true; continue; }
    const v = rest[++i];
    if (!v || v.startsWith('--')) usage(`${a} needs a value`);
    o[a.slice(2)] = v;
  } else if (!project && mode !== 'close') project = a;
  else usage(`unexpected argument ${a}`);
}

const readJson = (file) => JSON.parse(readFileSync(file, 'utf8'));
const hostOf = (url) => { try { return new URL(url).host.toLowerCase().replace(/\.+(?=:|$)/, ''); } catch { return ''; } };
const sameHost = (a, b) => a !== '' && a.replace(/^www\./, '') === b.replace(/^www\./, '');

// --- close: no project, no WordPress ----------------------------------------------------------
if (mode === 'close') {
  if (!o.dir || !RESULTS.includes(o.result)) usage(`close needs --dir and --result ${RESULTS.join('|')}`);
  const file = join(o.dir, 'deploy.json');
  let rec;
  try { rec = readJson(file); } catch (e) { usage(`no readable deploy.json in ${o.dir}: ${e.message}`); }
  if (rec.state === 'closed' && !(rec.result === 'regression' && o.result === 'rolled-back')) refuse(`this deploy already ended: ${rec.result}`);
  if (o.result === 'ok' && rec.state !== 'pushed' && rec.transport === 'envsync') refuse('nothing was pushed in this record, so it cannot end ok');
  writeFileSync(file, `${JSON.stringify({ ...rec, state: 'closed', result: o.result, closed_at: new Date().toISOString() }, null, 2)}\n`);
  process.stdout.write(`deploy: closed, ${o.result}\n`);
  process.exit(0);
}

// --- The project and its target ---------------------------------------------------------------
if (!project || !o.env) usage(`${mode} needs a project path and --env`);
const root = resolve(project);
let manifest;
try { manifest = readJson(join(root, '.wp-create.json')); } catch (e) { usage(`no readable .wp-create.json in ${root}: ${e.message}`); }
const envs = manifest.environments && typeof manifest.environments === 'object' ? manifest.environments : {};
const env = Object.hasOwn(envs, o.env) ? envs[o.env] : null;
const wrapper = typeof manifest.wp_cli?.wrapper === 'string' ? manifest.wp_cli.wrapper.trim() : '';
if (!wrapper) unmeasured('the manifest has no wp_cli.wrapper');
const slug = /^[A-Za-z0-9][A-Za-z0-9._-]*$/.test(manifest.project?.slug ?? '') ? manifest.project.slug : basename(root).replace(/[^A-Za-z0-9._-]/g, '-');
const deploys = process.env.WP_DEPLOY_DIR || join(homedir(), '.wp-deploys');
const targetHost = env ? hostOf(env.url) : '';

/** WP-CLI through the manifest's wrapper; the arguments never pass through a shell string. */
const wp = (...args) => {
  const r = spawnSync('bash', ['-c', `${wrapper} "$@"`, '_', ...args], { cwd: root, encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 });
  return { code: r.status ?? -1, out: r.stdout || '', err: r.stderr || '' };
};
const git = (dir, ...args) => {
  const r = spawnSync('git', ['-C', dir, ...args], { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 });
  return r.status === 0 ? r.stdout : null;
};
const isLocal = (host) => spawnSync('bash', ['-c', '. "$1" && host_is_local "$2"', '_', join(HERE, 'lib/local-host.sh'), host]).status === 0;

function probeSite() {
  const r = wp('eval', PROBE);
  const at = r.out.lastIndexOf('\nDEPLOY_PROBE:');
  if (r.code !== 0 || at === -1) unmeasured(`WP-CLI did not answer: ${(r.err || r.out).trim().split('\n').pop() || `exit ${r.code}`}`);
  try { return JSON.parse(r.out.slice(at + '\nDEPLOY_PROBE:'.length).split('\n')[0]); } catch (e) { return unmeasured(`the site's answer does not parse: ${e.message}`); }
}

/**
 * Every repository the deploy ships from, each once: the one that holds the site, the theme's own
 * and the parent theme's. Looking only at the first called a theme with uncommitted work clean.
 */
function repos(site) {
  const found = new Map();
  for (const dir of [root, site.theme, site.template]) {
    const here = dir && onHost(dir);
    if (!here || !existsSync(here)) continue;
    const top = git(here, 'rev-parse', '--show-toplevel')?.trim();
    if (top && !found.has(top)) found.set(top, git(top, 'rev-parse', '--verify', 'HEAD')?.trim() ?? null);
    // A repository git refuses to read (another owner) is not the same as no repository.
    else if (!top && existsSync(join(here, '.git'))) found.set(here, null);
  }
  return [...found].map(([top, commit]) => ({ top, commit }));
}
/** What a record is tied to: one commit per repository, in the order above. */
const commitOf = (list) => list.map((r) => r.commit).filter(Boolean).join('+') || null;

/** The scopes of this commit's finished staging deploys; one without EnvSync has no scope to name. */
function stagingScopes(commit) {
  if (!existsSync(deploys)) return [];
  return readdirSync(deploys).flatMap((d) => {
    try {
      const rec = readJson(join(deploys, d, 'deploy.json'));
      return rec.slug === slug && rec.root === root && rec.role === 'staging' && rec.result === 'ok' && rec.commit === commit ? [rec.scope ?? 'everything'] : [];
    } catch { return []; }
  });
}

/**
 * Where the host sees the plan. WP-CLI in a container prints its own path; the project is mounted
 * from here, so the part from wp-content on is the same. EnvSync is always given the path it printed.
 */
function onHost(file) {
  if (existsSync(file)) return file;
  const at = file.lastIndexOf('/wp-content/');
  return at === -1 ? file : join(root, file.slice(at));
}

/**
 * The saved plan names files; the report beside it (same timestamp, `schema: 1`) names rows and
 * plugins. Both are needed, and both must be the same plan.
 */
function loadPlan(printed) {
  const file = onHost(printed);
  const m = /^plan-(.+)-(\d{8}-\d{6})\.json$/.exec(basename(file));
  if (!m) usage('--plan takes the file `wp envsync diff` prints as "plan saved:" (plan-<env>-<time>.json)');
  let saved;
  try { saved = readJson(file); } catch (e) { unmeasured(`the plan is unreadable: ${e.message}`); }
  const beside = ['diff', 'push'].map((k) => join(dirname(file), `report-${k}-${m[1]}-${m[2]}.json`)).find((f) => existsSync(f));
  if (!beside) unmeasured(`no report beside ${basename(file)}: run \`wp envsync diff ${o.env}\` again`);
  let report;
  try { report = readJson(beside); } catch (e) { unmeasured(`the plan's report is unreadable: ${e.message}`); }
  if (report.schema !== 1 || report.direction !== 'push') unmeasured(`the plan's report is schema ${JSON.stringify(report.schema)}, direction ${JSON.stringify(report.direction)}: this tool reads schema 1 of a push`);
  if (!Array.isArray(saved.files?.push) || !Array.isArray(report.tables) || !Array.isArray(report.plugins)) unmeasured('the plan lacks its files, tables or plugins');
  if (saved.created !== report.created || saved.env !== report.env) unmeasured('the plan and the report beside it are not the same plan');
  // `push --force` adds the files that differ to the ones it sends, after the plan is saved.
  const files = report.first_deploy ? [...saved.files.push, ...(saved.files.conflict ?? [])] : saved.files.push;
  const drops = (report.drop_tables ?? []).filter((t) => t.why !== 'baseline').map((t) => t.name);
  return { files, report, mirror: Boolean(saved.mirror), drops, dropped: (report.drop_tables ?? []).map((t) => t.name) };
}

// --- check ------------------------------------------------------------------------------------
function check() {
  let failed = 0;
  const line = (status, id, detail) => {
    if (status === 'fail') failed++;
    process.stdout.write(`${status} ${id}: ${detail}\n`);
  };
  if (!env || !['staging', 'prod'].includes(env.role) || !targetHost) {
    line('fail', 'target', env
      ? `environments.${o.env} has role ${JSON.stringify(env.role)}; a deploy goes to staging or prod`
      : `environments.${o.env} is not in the manifest; record it with wp-config.mjs env-set`);
    return { failed };
  }
  line('pass', 'target', `${o.env} (${env.role}) ${env.url}`);

  const plan = o.plan ? loadPlan(o.plan) : null;
  const site = probeSite();
  const home = hostOf(site.home);
  if (sameHost(home, targetHost)) line('fail', 'source', `this site is the target (${home})`);
  else if (!isLocal(home)) line('fail', 'source', `${home} is not a development host; deploy from the local copy`);
  else line('pass', 'source', home);

  const all = repos(site);
  const commit = commitOf(all);
  if (!all.length) line('warn', 'git', 'no repository found, so this deploy cannot be tied to a commit');
  for (const r of all) {
    const at = r.commit?.slice(0, 12) ?? 'no commit yet';
    const status = git(r.top, 'status', '--porcelain');
    const rows = (status ?? '').split('\n').filter(Boolean);
    const dirty = rows.filter((l) => !l.startsWith('??'));
    if (status === null) line('fail', 'git', `git status fails in ${r.top}, so nobody knows what is uncommitted`);
    else if (dirty.length) line('fail', 'git', `${dirty.length} uncommitted change(s) in tracked files of ${r.top}, first: ${dirty[0].slice(3)}`);
    else if (rows.length) line('warn', 'git', `${at}, with ${rows.length} untracked path(s) in ${r.top}, first: ${rows[0].slice(3)}`);
    else line('pass', 'git', `${at} in ${r.top}`);
  }
  if (env.role === 'prod') {
    if (!Object.values(envs).some((e) => e?.role === 'staging')) line('warn', 'staging', 'the manifest has no staging environment');
    else {
      const scopes = commit ? stagingScopes(commit) : [];
      const wanted = plan?.report.scope;
      if (scopes.some((x) => x === 'everything' || x === wanted)) line('pass', 'staging', 'this commit was deployed to staging and held');
      else line('warn', 'staging', scopes.length ? `only ${[...new Set(scopes)].join(' and ')} of this commit was deployed to staging` : 'no finished staging deploy of this commit is on record');
    }
  }
  const marks = [site.isolated && 'mail capture', site.public === '0' && 'indexing off', site.anonymized > 0 && `${site.anonymized} anonymized record(s)`].filter(Boolean);
  if (marks.length) line('warn', 'clone', `this site is an isolated copy (${marks.join(', ')}); none of it may travel`);

  if (plan) checkPlan(site, line, plan);
  return { failed, commit };
}

function checkPlan(site, line, { files, report, mirror, drops, dropped }) {
  if (report.env !== o.env || !sameHost(hostOf(report.url), targetHost)) {
    line('fail', 'plan', `it goes to ${report.env} (${report.url}), and the manifest says ${o.env} is ${env.url}`);
    return;
  }
  if (mirror || drops.length) {
    line('fail', 'plan', mirror ? 'it was made with --mirror, which deletes what only the target has' : `it was made with --drop-tables: ${drops.join(', ')}`);
    return;
  }
  const s = report.summary ?? {};
  line('pass', 'plan', `scope ${report.scope}: ${s.files} file(s), ${s.delete} file(s) deleted, ${s.rows} row(s), ${s.conflicts} conflict(s)${report.first_deploy ? ', first deploy' : ''}`);

  if (dropped.length) line('warn', 'tables', `the plan drops ${dropped.join(', ')} on the target, dropped here since the last pull`);
  if (report.first_deploy) {
    const r = wp('envsync', 'status', o.env, '--json');
    let posts = null;
    try { posts = JSON.parse(r.out.slice(r.out.indexOf('{'))).envs[o.env].remote_posts; } catch { /* reported below */ }
    if (!Number.isInteger(posts)) line('fail', 'fresh', `EnvSync cannot count the target's posts, so nothing says it is a fresh install`);
    else if (posts > FRESH_POSTS) line('fail', 'fresh', `the target has ${posts} posts: it is not a fresh install. Run \`wp envsync pull ${o.env}\` first`);
    else line('pass', 'fresh', `the target has ${posts} post(s)`);
  }

  const leaked = [ISOLATION, ISOLATION_LOG].filter((f) => files.includes(f));
  if (leaked.length) line('fail', 'isolation', `the plan sends ${leaked.join(' and ')}: the target's mail would stop, or customer addresses would become public. Keep it out with \`wp envsync env add ${o.env} --add-exclude=${leaked.join(',')}\``);
  else line('pass', 'isolation', 'no clone file in the plan');

  // Without a baseline a forced push also overwrites the rows that differ (`prod_wins` in the report).
  const columns = report.first_deploy ? ['push', 'insert', 'delete', 'prod_wins'] : ['push', 'insert', 'delete'];
  const moved = report.tables.reduce((n, t) => n + columns.reduce((k, c) => k + (Number(t[c]) || 0), 0), 0);
  if (site.anonymized > 0 && moved > 0) line('fail', 'customers', `${moved} database row(s) would leave a site with ${site.anonymized} anonymized record(s). Send files only (--only=themes, plugins or uploads), or pull a fresh copy and redo the content there`);
  else line('pass', 'customers', moved ? 'no anonymized record on this site' : 'no database row in the plan');

  const table = report.tables.find((t) => t.name === site.options_table);
  const ids = columns.flatMap((c) => table?.ids?.[c] ?? []);
  const named = ids.filter((id) => Object.hasOwn(site.options, id)).map((id) => site.options[id]);
  if (named.length) {
    const names = [...new Set(named.map(([n]) => n))];
    // A fresh install has no value of its own to lose, so there the operator only has to know.
    line(report.first_deploy ? 'warn' : 'fail', 'settings', `the plan overwrites ${names.join(', ')} on the target${report.first_deploy ? '; set each one there after the push' : `. Keep them out with \`wp envsync env add ${o.env} --add-exclude-options=${names.join(',')}\``}`);
  } else line('pass', 'settings', 'no indexing, launch or payment option in the plan');
  const gone = table?.ids?.delete?.length ?? 0;
  if (gone) line('warn', 'settings-deleted', `${gone} option(s) deleted here cannot be named from this side: \`wp envsync diff ${o.env} --table=options --list=delete\``);

  const allowed = (o['allow-off'] ?? '').split(',').map((x) => x.trim()).filter(Boolean);
  const off = report.plugins.filter((p) => p.change === 'turns off').map((p) => p.slug);
  const refused = off.filter((x) => !allowed.includes(x));
  if (refused.length) line('fail', 'plugins', `the plan turns off ${refused.join(', ')} on the target. Keep plugin activation out with \`wp envsync env add ${o.env} --add-exclude-options=active_plugins\`, or name each one in --allow-off when that is the change being shipped`);
  else line('pass', 'plugins', off.length ? `turns off ${off.join(', ')}, as asked` : 'none is turned off');
  const on = report.plugins.filter((p) => p.change === 'turns on').map((p) => p.slug);
  if (on.length) line('warn', 'plugins-on', `the plan turns on ${on.join(', ')} on the target`);
}

if (mode === 'open') {
  if (!env || !['staging', 'prod'].includes(env.role) || !targetHost) refuse(`environments.${o.env} is not a staging or prod environment of the manifest`);
  const commit = commitOf(repos(probeSite()));
  const at = new Date();
  const dir = join(deploys, `${slug}-${at.toISOString().replace(/[-:]|\.\d+/g, '')}-${o.env}`);
  mkdirSync(deploys, { recursive: true, mode: 0o700 });
  try { mkdirSync(dir, { mode: 0o700 }); } catch (e) { refuse(`cannot create ${dir}: ${e.message}`); }
  const rec = { tool: 'deploy', version: 1, slug, root, env: o.env, role: env.role, url: env.url, transport: env.sync?.tool ?? 'manual', commit, opened_at: at.toISOString(), state: 'open' };
  writeFileSync(join(dir, 'deploy.json'), `${JSON.stringify(rec, null, 2)}\n`, { mode: 0o600 });
  process.stdout.write(`${dir}\n`);
  process.exit(0);
}

if (mode === 'push') {
  for (const k of ['plan', 'dir', 'confirm']) if (!o[k]) usage(`push needs --${k}`);
  if (existsSync(o.plan)) o.plan = resolve(o.plan);
}
const result = check();
if (result.failed) {
  process.stdout.write(`deploy: blocked, ${result.failed} failed\n`);
  process.exit(1);
}
if (mode === 'check') {
  process.stdout.write('deploy: ready\n');
  process.exit(0);
}

// --- push -------------------------------------------------------------------------------------
if (env.sync?.tool !== 'envsync') refuse(`environments.${o.env} has no EnvSync; the operator ships it their own way`);
if (o.confirm !== targetHost) refuse(`--confirm must be the target's host, typed by the operator: ${o.confirm} is not ${targetHost}`);
const recordFile = join(o.dir, 'deploy.json');
let record;
try { record = readJson(recordFile); } catch (e) { usage(`no readable deploy.json in ${o.dir} (run open first): ${e.message}`); }
if (record.state !== 'open' || record.env !== o.env || record.root !== root) refuse('that folder is not an open deploy of this project to this environment');
if (record.commit !== result.commit) refuse('the commit changed since this deploy was opened; open a new one');
const { report } = loadPlan(o.plan);
if (Boolean(report.first_deploy) !== Boolean(o.first)) refuse(o.first ? 'EnvSync has a baseline for this target: --first is only for a fresh install' : 'EnvSync has no baseline for this target: pull first, or pass --first when it is a fresh install');

const save = (extra) => { record = { ...record, ...extra }; writeFileSync(recordFile, `${JSON.stringify(record, null, 2)}\n`); };
save({ state: 'pushing', plan: o.plan, scope: report.scope, summary: report.summary, pushed_at: new Date().toISOString() });
const pushed = wp('envsync', 'push', o.env, '--yes', `--plan=${o.plan}`, ...(o.first ? ['--force'] : []));
process.stdout.write(pushed.out);
process.stderr.write(pushed.err);
let run = null;
try { run = readJson(join(dirname(onHost(o.plan)), '..', 'runs', `push-${o.env}-latest.json`)); } catch { /* reported below */ }
// The file is of the last run; one that started before this push says nothing about it.
if (run && !(run.started * 1000 >= Date.parse(record.pushed_at) - 1000)) run = null;
if (pushed.code !== 0 || !run?.ok) {
  save({ state: 'failed', job: run?.job ?? null, phase: run?.phase ?? null });
  refuse(`the push did not finish (${run ? `phase ${run.phase}: ${run.error}` : `exit ${pushed.code}, no run record`}). Read \`wp envsync status ${o.env} --json\` before anything else`);
}
save({ state: 'pushed', job: run.job, stale: run.stale ?? [] });
process.stdout.write(`deploy: pushed, job ${run.job}\n`);
process.exit(0);
