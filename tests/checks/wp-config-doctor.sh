#!/usr/bin/env bash
# `wp-config.mjs doctor` runs every read-only check in one call: manifest, generated context
# block, drift, tool state git would commit, files a killed writer left. Pins that one failing
# row never hides the next, that a check which could not run is never `ok`, the exit code for
# each state, and that nothing in the site is written.
set -euo pipefail
cd "$(dirname "$0")/../.."
. tests/lib/assert.sh
require_tool node
require_tool git
cfg="$PWD/bin/wp-config.mjs"
tmp=$(mktemp -d); export WP_BUILDER_BACKUP_DIR="$tmp/backups"; trap 'rm -rf "${tmp:?}"' EXIT
site="$tmp/site"; m="$site/.wp-create.json"
mkdir -p "$tmp/bin" "$site/wp-content/themes/custom" "$site/wp-content/plugins/own-a"
touch "$site/wp-load.php" "$site/wp-config.php"
probe() {
  printf '{"home":"https://x.test","blogname":"X","locale":"en_US","pll_default":null,"pll_languages":[],"multisite":false,"php":"8.2.1","wp":"6.8","stylesheet":"custom","template":"custom","theme_path":"wp-content/themes/custom","parent_path":null,"theme_known_to_updater":false,"parent_known_to_updater":null,"plugins":[{"file":"own-a/own-a.php","slug":"own-a","name":"own-a","update_uri":"","active":%s,"known_to_updater":false,"path":"wp-content/plugins/own-a"}],"mu_plugins":[],"mu_path":"wp-content/mu-plugins"}' "$1" >"$tmp/probe.json"
}
cat >"$tmp/bin/wp" <<SH
#!/usr/bin/env bash
[ -e "$tmp/down" ] && { echo 'Error establishing a database connection' >&2; exit 1; }
printf '<<WPCB-PROBE>>'; cat "$tmp/probe.json"; printf '<<END-WPCB-PROBE>>\n'
SH
chmod +x "$tmp/bin/wp"; export PATH="$tmp/bin:$PATH"
snap() { (cd "$site" && find . -path ./.git -prune -o -printf '%p %T@ %s\n' | sort); }
# doctor <want-exit> <what>: runs it, compares the exit code and checks the site is untouched.
doctor() {
  local before; before=$(snap); rc=0
  out=$(node "$cfg" doctor "$site" 2>&1) || rc=$?
  [ "$rc" = "$1" ] || fail "$2: exit $rc, want $1: $out"
  [ "$(snap)" = "$before" ] || fail "$2: doctor changed the site"
}
says() { case "$out" in *"$1"*) ;; *) fail "did not say: $1 -- $out" ;; esac; }
silent() { case "$out" in *"$1"*) fail "said: $1 -- $out" ;; esac; }
edit() { node -e 'const fs=require("fs"),f=process.argv[1],j=JSON.parse(fs.readFileSync(f));eval(process.argv[2]);fs.writeFileSync(f,JSON.stringify(j,null,2)+"\n")' "$m" "$1"; }

probe true
doctor 3 'no manifest'; says '/wp-adopt'; says 'skip  drift'; says 'ok    locks'
node "$cfg" adopt "$site" >/dev/null || fail "adopt failed"
/bin/cp "$m" "$tmp/good.json"
doctor 0 'a healthy site'; silent 'warn'; silent 'FAIL'

# plugins.installed as objects is the same list, not drift.
edit 'j.plugins.installed=j.plugins.installed.map((slug)=>({slug,version:"1.0"}))'
rc=0; out=$(node "$cfg" drift "$site" 2>&1) || rc=$?
[ "$rc" = 0 ] || fail "object entries read as drift: $out"
node "$cfg" keep-inactive "$site" own-a >/dev/null || fail "keep-inactive failed on object entries"
[ "$(node -p 'JSON.parse(fs.readFileSync(process.argv[1])).plugins.installed.length' "$m")" = 1 ] || fail "keep-inactive listed own-a twice"
node "$cfg" remove-plugin "$site" own-a >"$tmp/removed" || fail "remove-plugin failed on object entries"
need_token "$tmp/removed" 'removed own-a' "remove-plugin does not see an object entry"
/bin/cp -f "$tmp/good.json" "$m"; node "$cfg" render-context "$site" >/dev/null

# Three rows at once: none hides another, and the worst decides the exit code.
git -C "$site" init -q
probe false
mkdir "$m.lock"; touch -d '2 minutes ago' "$m.lock"
doctor 4 'drift, ignores and a lock'
says 'warn  drift'; says 'wp-config.mjs refresh'; says 'warn  gitignore'; says '.wp-create.local.json'; says '.wp-create.json.lock was left'
sed -i 's/wp-create:begin -->/&\nedited by hand/' "$site/.claude/CLAUDE.md"
doctor 1 'an edited context block as well'
says 'FAIL  context'; says 'render-context'; says 'warn  drift'; says 'warn  gitignore'; says 'warn  locks'
rmdir "$m.lock"

# A lock in use is not a leftover.
mkdir "$m.lock"; doctor 1 'a fresh lock'; says 'ok    locks'; rmdir "$m.lock"
node "$cfg" render-context "$site" >/dev/null

# The site is down: not checked is a failure to measure, never `ok`.
touch "$tmp/down"; doctor 1 'WordPress down'; says 'drift      not checked'; silent 'ok    drift'; rm "$tmp/down"

# What cannot be read is a failing row, and the rows after it still print.
mv "$site/.claude/CLAUDE.md" "$tmp/claude.md"; mkdir "$site/.claude/CLAUDE.md"
doctor 1 'an unreadable CLAUDE.md'; says 'FAIL  context    not checked'; says 'ok    locks'
rmdir "$site/.claude/CLAUDE.md"
doctor 4 'no CLAUDE.md at all'; says 'ok    context    no .claude/CLAUDE.md'
mv "$tmp/claude.md" "$site/.claude/CLAUDE.md"
if [ "$(id -u)" != 0 ]; then # root reads it anyway
  chmod 000 "$site/.claude"; rc=0; out=$(node "$cfg" doctor "$site" 2>&1) || rc=$?; chmod 755 "$site/.claude"
  [ "$rc" = 1 ] || fail "a .claude it may not enter: exit $rc, want 1: $out"
  says 'FAIL  context    not checked'
fi
# A CI runner sets safe.directory=* in its git config, and then git refuses nothing.
export GIT_TEST_ASSUME_DIFFERENT_OWNER=1 GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_GLOBAL=/dev/null
doctor 1 'a repository git refuses to read'; says 'FAIL  gitignore  not checked'
unset GIT_TEST_ASSUME_DIFFERENT_OWNER GIT_CONFIG_SYSTEM GIT_CONFIG_GLOBAL

echo null >"$m"; doctor 1 'a manifest that is not an object'; says 'FAIL  manifest'
printf '{ broken' >"$m"; doctor 1 'a manifest that does not parse'; says 'not valid JSON'; says 'skip  drift'; says 'warn  gitignore'
rc=0; node "$cfg" doctor "$tmp/none" >/dev/null 2>&1 || rc=$?; [ "$rc" = 1 ] || fail "a missing directory exits $rc, want 1"

need_token README.md 'doctor <project>' 'the troubleshooting table does not offer doctor'
echo "PASS: wp-config.mjs doctor reports every check in one read-only call"
