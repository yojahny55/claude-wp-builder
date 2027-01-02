#!/usr/bin/env bash
# A clone is made safe by changing its own database and files, and a sync tool ships those
# changes like any other work. Measured between two stores with EnvSync 0.9.28: one ordinary
# push from an isolated clone left the target with indexing off, Stripe off and deactivated,
# all mail captured and a customer renamed to customer2@example.invalid. bin/deploy.mjs refuses
# such a plan. This check runs it against a fake WP-CLI: one red case per block, a clean plan,
# the refusals of push, and the record that lets a staging deploy count for production.
set -euo pipefail
. "$(dirname "$0")/../lib/assert.sh"
cd "$(dirname "$0")/../.." || exit 1

cmd=commands/wp-deploy.md
tool=$PWD/bin/deploy.mjs

# --- the contract in the prose -----------------------------------------------------------------
need_token "$cmd" 'Never run from `/wp-yolo`, nor from any other command.' "$cmd may be driven by another command"
need_token "$cmd" "**type the target's host exactly**" "$cmd lost the typed confirmation"
need_token "$cmd" 'never take "yes" instead' "$cmd takes a yes for the typed host"
need_token "$cmd" 'Never use `--mirror`' "$cmd no longer rules --mirror out"
need_token "$cmd" 'The rollback is never' "$cmd rolls back on its own"
need_token "$cmd" 'never push a plan the operator has not seen' "$cmd may push an unseen plan"
need_token "$cmd" 'bin/prod-gate.sh' "$cmd measures production without the pacing gate"
need_token "$cmd" 'no flag passes this one' "$cmd offers a way past anonymized customers"
[ "$(grep -c -- '--force' "$cmd")" -eq 1 ] || fail "$cmd names --force outside the first deploy"
for f in commands/*.md agents/*.md; do
  [ "$f" = "$cmd" ] && continue
  if [ "$(grep -c 'bin/deploy.mjs' "$f")" -gt 0 ]; then fail "$f drives a deploy"; fi
done
# The measurements stand on both sides of the push.
at() { grep -nF -- "$1" "$cmd" | sed -n 1p | cut -d: -f1; }
check=$(at 'check "${2}" --env "${3}" --plan'); before=$(at 'before.json"'); host=$(at "**type the target's host")
push=$(at 'deploy.mjs" push'); compare=$(at 'canary.mjs" compare'); undo=$(at 'envsync rollback')
[ "$check" -lt "$before" ] && [ "$before" -lt "$host" ] && [ "$host" -lt "$push" ] \
  && [ "$push" -lt "$compare" ] && [ "$compare" -lt "$undo" ] \
  || fail "$cmd lost its order: check, measure, confirm, push, compare, way back"

require_tool node git

tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
site=$tmp/site
plans=$site/wp-content/envsync-x/plans
runs=$site/wp-content/envsync-x/runs
mkdir -p "$plans" "$runs" "$tmp/fake"
export WP_DEPLOY_DIR=$tmp/deploys FAKE=$tmp/fake FAKE_RUNS=$runs

# The fake WP-CLI: `eval` answers the probe, `envsync push` logs its arguments and leaves a run record.
cat > "$tmp/wp" <<'WP'
#!/usr/bin/env bash
case "$1" in
  eval)
    [ -f "$FAKE/dead" ] && { echo "Error: no database" >&2; exit 1; }
    printf 'Notice: noise\n\nDEPLOY_PROBE:%s\n' "$(cat "$FAKE/probe")" ;;
  envsync)
    [ "$2" = status ] && { [ -f "$FAKE/posts" ] && printf 'noise {"envs":{"staging":{"remote_posts":%s}}}' "$(cat "$FAKE/posts")" | sed 's/^noise //'; exit 0; }
    echo "$*" >> "$FAKE/pushes"
    ok=1; [ -f "$FAKE/fail" ] && ok=0
    [ -f "$FAKE/no-run" ] || node -e '
      const [f, ok] = process.argv.slice(1);
      require("fs").writeFileSync(f, JSON.stringify({ ok: ok === "1", job: "J1", phase: ok === "1" ? "done" : "job",
        error: ok === "1" ? null : "boom", started: Math.floor(Date.now() / 1000), stale: [] }));' \
      "$FAKE_RUNS/push-$3-latest.json" "$ok"
    [ "$ok" = 1 ] ;;
esac
WP
chmod +x "$tmp/wp"

BOTH='{"staging":{"role":"staging","url":"https://stage.example.com","sync":{"tool":"envsync","transport":"https"}},
 "prod":{"role":"prod","url":"https://www.example.com","sync":{"tool":"envsync","transport":"https"}}}'
manifest() { printf '{"project":{"slug":"demo"},"wp_cli":{"wrapper":"%s"},"environments":%s}' "$tmp/wp" "$1" > "$site/.wp-create.json"; }

# probe [js that edits p]
probe() {
  node -e '
    const p = { home: "http://demo.test", options_table: "wp_options", anonymized: 0, public: "1", isolated: false, theme: process.argv[1],
      options: { 34: ["blog_public", "state"], 50: ["woocommerce_stripe_settings", "payment"] } };
    eval(process.argv[2] || "");
    require("fs").writeFileSync(process.env.FAKE + "/probe", JSON.stringify(p));' "$site" "${1:-}"
}

# plan <env> <url> [js that edits s (the saved plan) and r (its report)]: the path is left in $P
n=0
plan() {
  local stamp
  n=$((n + 1)); stamp=$(printf '20260101-%06d' "$n"); P=$plans/plan-$1-$stamp.json
  node -e '
    const [f, rf, env, url, js] = process.argv.slice(1);
    const s = { env, created: 1000, files: { push: ["themes/demo/style.css"], delete: [] } };
    const r = { schema: 1, kind: "diff", env, url, created: 1000, direction: "push", first_deploy: false, scope: "everything",
      summary: { files: 1, delete: 0, rows: 1, conflicts: 0 }, plugins: [{ slug: "seo", change: "stays on" }],
      tables: [{ name: "wp_posts", push: 1, insert: 0, delete: 0, prod_wins: 0, ids: { push: ["7"] } }] };
    const opt = (col, ...ids) => r.tables.push({ name: "wp_options", push: 0, insert: 0, delete: 0, prod_wins: 0, [col]: ids.length, ids: { [col]: ids } });
    eval(js || "");
    require("fs").writeFileSync(f, JSON.stringify(s));
    if (!globalThis.noReport) require("fs").writeFileSync(rf, JSON.stringify(r));' \
    "$P" "$plans/report-diff-$1-$stamp.json" "$1" "$2" "${3:-}"
}

# run <exit> <text> <args...>
run() {
  local want=$1 text=$2 out rc=0
  shift 2
  out=$(node "$tool" "$@" 2>&1) || rc=$?
  [ "$rc" = "$want" ] || fail "deploy.mjs $1 exited $rc, want $want ($text): $out"
  case "$out" in *"$text"*) ;; *) fail "deploy.mjs $1 did not say: $text -- $out" ;; esac
}
gitq() { git -C "$site" -c user.name=t -c user.email=t@example.invalid "$@" >/dev/null 2>&1; }
STAGE=https://stage.example.com
PROD=https://www.example.com

manifest "$BOTH"; probe
printf 'wp-content/envsync-x/\n' > "$site/.gitignore"
gitq init; gitq add -A; gitq commit -m one

# --- check, the local side ---------------------------------------------------------------------
run 0 'deploy: ready' check "$site" --env staging
run 0 'warn staging: no finished staging deploy' check "$site" --env prod
run 1 'fail target: environments.nope is not in the manifest' check "$site" --env nope
run 1 'is not in the manifest' check "$site" --env constructor
touch "$FAKE/dead"; run 2 'unmeasured: WP-CLI did not answer' check "$site" --env staging; rm "$tmp/fake/dead"
probe 'p.home = "https://example.com"'; run 1 'fail source: this site is the target' check "$site" --env prod
probe 'p.home = "https://192.0.2.7"'; run 1 'is not a development host' check "$site" --env prod
probe 'p.isolated = true'; run 0 'warn clone: this site is an isolated copy (mail capture)' check "$site" --env staging
probe
echo x > "$site/new.txt"; run 0 'warn git' check "$site" --env staging
echo y >> "$site/.gitignore"; run 1 'fail git: 1 uncommitted change' check "$site" --env staging
gitq checkout -- .gitignore

# The theme in a repository of its own, and a child theme's parent in a third one: each is checked.
for t in child parent; do
  mkdir -p "$site/wp-content/themes/$t"; echo a > "$site/wp-content/themes/$t/style.css"
  ( cd "$site/wp-content/themes/$t"; git init; git add -A; git -c user.name=t -c user.email=t@example.invalid commit -m t ) >/dev/null 2>&1
done
/bin/cp "$site/.gitignore" "$tmp/ignore"; printf 'wp-content/themes/child/\nwp-content/themes/parent/\n' >> "$site/.gitignore"; gitq commit -am ignore
probe 'p.theme += "/wp-content/themes/child"; p.template = "/var/www/html/wp-content/themes/parent"'
run 0 'deploy: ready' check "$site" --env staging
echo b >> "$site/wp-content/themes/child/style.css"; run 1 'uncommitted change(s) in tracked files of' check "$site" --env staging
git -C "$site/wp-content/themes/child" checkout -q -- style.css
echo b >> "$site/wp-content/themes/parent/style.css"; run 1 'themes/parent, first: style.css' check "$site" --env staging
git -C "$site/wp-content/themes/parent" checkout -q -- style.css
DT=$(node "$tool" open "$site" --env staging) || fail "open failed: $DT"
[ "$(node -p 'JSON.parse(require("fs").readFileSync(process.argv[1])).commit.split("+").length' "$DT/deploy.json")" = 3 ] || fail "the record does not hold one commit per repository"
rm -rf "${tmp:?}/deploys" "${site:?}/wp-content/themes"
/bin/cp "$tmp/ignore" "$site/.gitignore"; gitq commit -am unignore
probe

# --- check, the plan ---------------------------------------------------------------------------
c() { run "$1" "$2" check "$site" --env staging --plan "$P"; }
plan staging $STAGE; c 0 'deploy: ready'
plan staging $STAGE 's.files.push.push("mu-plugins/00-clone-isolation.php")'; c 1 'fail isolation'
plan staging $STAGE 's.files.push.push("clone-mail.log")'; c 1 'customer addresses would become public'
plan staging $STAGE 'opt("push", "34")'; c 1 'add-exclude-options=blog_public'
plan staging $STAGE 'opt("insert", "50")'; c 1 'fail settings: the plan overwrites woocommerce_stripe_settings'
plan staging $STAGE 'opt("prod_wins", "34")'; c 0 'deploy: ready'
plan staging $STAGE 'opt("push", "99")'; c 0 'pass settings'
plan staging $STAGE 'opt("delete", "99")'; c 0 'warn settings-deleted'
plan staging $STAGE 'r.plugins.push({ slug: "pay", change: "turns off" })'; c 1 'fail plugins: the plan turns off pay'
run 0 'turns off pay, as asked' check "$site" --env staging --plan "$P" --allow-off pay
run 1 'fail plugins' check "$site" --env staging --plan "$P" --allow-off other
probe 'p.anonymized = 3'
plan staging $STAGE; c 1 'fail customers'
plan staging $STAGE 'r.tables = []'; c 0 'no database row in the plan'
probe
plan staging $STAGE 's.mirror = true'; c 1 'made with --mirror'
plan staging $STAGE 'r.drop_tables = [{ name: "wp_x", rows: 1, why: "asked" }]'; c 1 'made with --drop-tables: wp_x'
plan staging $STAGE 'r.drop_tables = [{ name: "wp_x", rows: 1, why: "baseline" }]'; c 0 'warn tables: the plan drops wp_x'
# A site that differs keeps its own file, except under the --force of a first deploy.
plan staging $STAGE 's.files.conflict = ["clone-mail.log"]'; c 0 'pass isolation'
echo 4 > "$FAKE/posts"
plan staging $STAGE 'r.first_deploy = true; s.files.conflict = ["clone-mail.log"]'; c 1 'fail isolation'
# "First deploy" is this side's lack of a baseline: a live target is not one.
plan staging $STAGE 'r.first_deploy = true'; c 0 'pass fresh: the target has 4 post(s)'
echo 6 > "$FAKE/posts"; c 1 'fail fresh: the target has 6 posts'
echo null > "$FAKE/posts"; c 1 "cannot count the target's posts"
rm "$tmp/fake/posts"; c 1 "cannot count the target's posts"
echo 4 > "$FAKE/posts"
# A first deploy forces the rows that differ, so they count; a fresh install has no settings to lose.
plan staging $STAGE 'r.first_deploy = true; opt("prod_wins", "34")'; c 0 'warn settings: the plan overwrites blog_public'
plan staging https://other.example.com; c 1 'fail plan: it goes to'
plan prod $PROD; c 1 'fail plan: it goes to prod'
plan staging $STAGE 'r.schema = 2'; c 2 'reads schema 1'
plan staging $STAGE 'r.created = 5'; c 2 'not the same plan'
plan staging $STAGE 'globalThis.noReport = 1'; c 2 'no report beside'
plan staging $STAGE; echo '{' > "$P"; c 2 'the plan is unreadable'
# WP-CLI in a container prints its own path for the same file.
plan staging $STAGE; run 0 'deploy: ready' check "$site" --env staging --plan "/var/www/html/wp-content/envsync-x/plans/${P##*/}"
run 64 'plan saved' check "$site" --env staging --plan "$site/.wp-create.json"
[ ! -e "$WP_DEPLOY_DIR" ] || fail "check wrote a record"
[ ! -e "$FAKE/pushes" ] || fail "check called envsync"

# --- open, push, close -------------------------------------------------------------------------
# Record folders are named to the second, so two opens in a row need a new one.
open_new() { sleep 1; D=$(node "$tool" open "$site" --env staging) || fail "open failed: $D"; }
p() { run "$1" "$2" push "$site" --env staging --plan "$P" --dir "$D" --confirm "${@:3}"; }
HOST=stage.example.com
open_new
[ "$(node -p '(require("fs").statSync(process.argv[1]).mode & 511).toString(8)' "$D")" = 700 ] || fail "the record folder is not private"
plan staging $STAGE 'opt("push", "34")'; p 1 'deploy: blocked' $HOST
plan staging $STAGE 'r.first_deploy = true'; p 1 'no baseline for this target' $HOST
plan staging $STAGE
p 1 'refused: --confirm must be' yes
p 1 '--first is only for a fresh install' $HOST --first
run 1 'cannot end ok' close --dir "$D" --result ok
[ ! -e "$FAKE/pushes" ] || fail "a refused push reached envsync: $(cat "$FAKE/pushes")"
p 0 'deploy: pushed, job J1' $HOST
[ "$(cat "$FAKE/pushes")" = "envsync push staging --yes --plan=$P" ] || fail "push ran: $(cat "$FAKE/pushes")"
p 1 'not an open deploy' $HOST
run 0 'warn staging' check "$site" --env prod # pushed, not judged yet
run 0 'closed, regression' close --dir "$D" --result regression
run 0 'warn staging' check "$site" --env prod
run 1 'this deploy already ended: regression' close --dir "$D" --result ok
run 0 'closed, rolled-back' close --dir "$D" --result rolled-back
open_new
p 0 'deploy: pushed' $HOST
run 0 'closed, ok' close --dir "$D" --result ok
run 0 'pass staging' check "$site" --env prod
gitq commit --allow-empty -m two
run 0 'warn staging' check "$site" --env prod

open_new; gitq commit --allow-empty -m three
p 1 'the commit changed' $HOST
open_new; touch "$FAKE/fail"
p 1 'the push did not finish (phase job: boom)' $HOST
need_token "$D/deploy.json" '"state": "failed"' "a failed push is not recorded as failed"
rm "$tmp/fake/fail" "$tmp/site/wp-content/envsync-x/runs/push-staging-latest.json"
open_new; touch "$FAKE/no-run"
p 1 'no run record' $HOST
rm "$tmp/fake/no-run"
open_new; plan staging $STAGE 'r.first_deploy = true'
p 0 'deploy: pushed' $HOST --first
[ "$(tail -n 1 "$FAKE/pushes")" = "envsync push staging --yes --plan=$P --force" ] || fail "a first deploy did not force"

# Staging counts for what was shipped to it.
run 0 'closed, ok' close --dir "$D" --result ok
gitq commit --allow-empty -m uploads
open_new; plan staging $STAGE 'r.scope = "uploads"'
p 0 'deploy: pushed' $HOST
run 0 'closed, ok' close --dir "$D" --result ok
run 0 'warn staging: only uploads of this commit' check "$site" --env prod
plan prod $PROD 'r.scope = "uploads"'; run 0 'pass staging' check "$site" --env prod --plan "$P"
# A repository git cannot read is not a clean one.
/bin/cp "$site/.git/index" "$tmp/index"; echo broken > "$site/.git/index"
run 1 'fail git: git status fails' check "$site" --env staging
/bin/cp "$tmp/index" "$site/.git/index"

# No EnvSync: nothing is pushed, and the record can still end ok.
manifest '{"staging":{"role":"staging","url":"https://stage.example.com"}}'; gitq commit -am four
open_new; plan staging $STAGE
p 1 'has no EnvSync' $HOST
run 0 'closed, ok' close --dir "$D" --result ok
run 64 'usage' check
run 64 'takes no --yes' push "$site" --yes

echo "PASS: /wp-deploy keeps clone marks, customers and payment settings at home, and pushes only the plan it checked"
