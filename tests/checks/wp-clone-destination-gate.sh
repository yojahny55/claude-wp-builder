#!/usr/bin/env bash
# /wp-clone ran `wp db import` against the destination twice -- once per path -- with no
# backup, no existence check and no confirmation. A dump carries DROP TABLE / CREATE TABLE,
# so the import does not merge into the destination database, it replaces it; rsync
# overwrites matching paths under wp-content/uploads/ the same way.
#
# The destination is a local development site, which is exactly where unpushed work lives:
# seeded content, ACF values, test orders, a demo built that afternoon. /wp-seed carries a
# whole ownership model so it never overwrites a client's work inside a database. Replacing
# that database wholesale was one command with no prompt.
#
# This pins the gate, and above all that it is reached from BOTH write paths.
set -euo pipefail
cd "$(dirname "$0")/../.."
fail() { echo "FAIL: $*"; exit 1; }

. tests/checks/lib/expand-command.sh; expand_command commands/wp-clone.md; f=$EXPANDED
[ -f "$f" ] || fail "$f is missing"
need() { grep -Fq "$1" "$f" || fail "$f $2"; }

need 'Step 1.5: The Destination Gate' 'has no destination gate'

# Written once, reached from both paths. A second copy would drift, and the copy that
# drifted would be the one guarding the path nobody tested.
invocations=$(grep -c 'Step 1.5 (The Destination Gate)' "$f" || true)
[ "${invocations:-0}" -ge 4 ] \
  || fail "$f invokes the gate ${invocations:-0} time(s); each path's first write must reach it"

# Every destructive site must be downstream of an invocation. Checked by position, because
# prose saying "run the gate" somewhere after the import would read correct and guard nothing.
gate_a=$(grep -n 'Now run Step 1.5 (The Destination Gate)' "$f" | sed -n 1p | cut -d: -f1 || true)
# Path A imports the dump it captured into a variable; Path B imports the operator's
# --sql= file. Anchoring on "db import" plus the variable name identifies A without
# depending on the exact quoting of the path, which is how this check broke once already.
imp_a=$(grep -n 'db import' "$f" | grep 'LOCAL_DUMP' | sed -n 1p | cut -d: -f1 || true)
gate_b=$(grep -n 'Now run Step 1.5 (The Destination Gate)' "$f" | sed -n 2p | cut -d: -f1 || true)
imp_b=$(grep -n 'db import /path/to/dump.sql' "$f" | sed -n 1p | cut -d: -f1 || true)
for pair in "A:$gate_a:$imp_a" "B:$gate_b:$imp_b"; do
  IFS=: read -r label g i <<<"$pair"
  [ -n "$g" ] || fail "$f path $label never invokes the destination gate before its import"
  [ -n "$i" ] || fail "$f path $label no longer imports where this check expects it"
  [ "$g" -lt "$i" ] \
    || fail "$f path $label invokes the gate at line $g, AFTER its import at line $i -- a gate downstream of the write it guards is not a gate"
done

# The measurement. `wp db tables` takes no `--format=count`; with `|| echo 0` behind it every
# destination read as empty, and the gate above never spoke.
need 'bin/clone-destination.sh' 'does not measure the destination with the script'
if grep -E 'db tables.*(--format=count|\|\| echo 0)' "$f" >/dev/null; then fail "$f turns a failed table count into 0 again"; fi
need 'Not knowing is not empty' 'does not stop when the destination cannot be measured'
need 'add `--db-only`' 'counts the uploads this clone copied itself as the destination content'
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/site/wp-content/uploads" "$T/bin"; touch "$T/site/wp-config.php"
cat > "$T/bin/wp" <<'WP'
#!/usr/bin/env bash
case "$1 $2" in
  "config get") echo wp_ ;;
  "db query")
    [ -z "${DB_ERR:-}" ] || { echo "$DB_ERR" >&2; exit 1; }
    case "$3" in
      'SHOW TABLES') [ -z "${TABLES-wp_posts wp_options wp_users}" ] || printf '%s\n' ${TABLES-wp_posts wp_options wp_users} ;;
      *wp_posts*) echo "${POSTS:-0}" ;;
      *wp_users*) echo "${USERS:-1}" ;;
    esac ;;
  *) exit 1 ;;
esac
WP
chmod +x "$T/bin/wp"
dest() { # dest <exit> <text> [args]
  local want=$1 text=$2 out rc=0; shift 2
  out=$(PATH="$T/bin:$PATH" bash bin/clone-destination.sh "$T/site" --wrapper wp "$@" 2>&1) || rc=$?
  [ "$rc" = "$want" ] || fail "clone-destination exited $rc, want $want ($text): $out"
  case "$out" in *"$text"*) ;; *) fail "clone-destination did not say '$text': $out" ;; esac
}
dest 0 'destination: fresh'
TABLES='' dest 0 'destination: empty'
POSTS=47 dest 10 'destination: occupied (3 tables, 47 pieces of content'
USERS=2 dest 10 'destination: occupied'
TABLES='other_posts other_options' dest 10 'destination: occupied'
DB_ERR="ERROR 1049 (42000): Unknown database 'x'" dest 0 'destination: empty'
DB_ERR="ERROR 2002 (HY000): Can't connect" dest 2 'do not import'
touch "$T/site/wp-content/uploads/index.html"; dest 0 'destination: fresh'
touch "$T/site/wp-content/uploads/photo.jpg"; dest 10 '1 uploaded files'
dest 0 'destination: fresh' --db-only
# In a container wp-config.php sits in a volume: its absence here says nothing, WP-CLI does.
rm "$T/site/wp-config.php"; POSTS=5 dest 10 '5 pieces of content'
NOCFG="Error: 'wp-config.php' not found."
DB_ERR=$NOCFG dest 10 'no wp-config.php'
rm "$T/site/wp-content/uploads/photo.jpg"; DB_ERR=$NOCFG dest 0 'destination: empty'
[ "$(bash bin/clone-destination.sh "$T/site")" = 'destination: empty (no wp-config.php, 0 uploaded files)' ] || fail "a directory nothing set up is not empty"
mkdir -p "$T/outer/new"; touch "$T/outer/wp-config.php" "$T/outer/wp-settings.php"
[ "$(bash bin/clone-destination.sh "$T/outer/new")" = 'destination: empty (no wp-config.php, 0 uploaded files)' ] || fail "a new directory inside another site reads that site's wp-config.php"
echo '{"project":{"slug":"x"}}' > "$T/site/.wp-create.json"
rc=0; bash bin/clone-destination.sh "$T/site" >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "a manifest with no wrapper exited $rc, want 2: it is a project nobody could ask"

# The ordinary case must stay quiet, or the gate becomes noise people click through and the
# one run that mattered looks like all the others.
need 'empty destination proceeds silently' \
  'does not keep the gate quiet on an empty destination -- a gate that fires every run is one people learn to skip'

# Back up BEFORE asking. A refusal the operator overrides is still a refusal they overrode
# with no copy taken if the export waits for the answer.
need 'back it up **before** asking anything' 'does not take the backup before prompting'
need '.wp-clone-backups' 'does not put the backup outside the project'
need 'shares the fate of the thing it protects' \
  'does not explain why the backup lives outside wp-content -- inside, the next rsync or an rm -rf takes it too'
need 'Print the full path' 'does not print where the backup went'

# "Overwrite?" is a question nobody can answer. What is there is.
need 'Do not ask "overwrite?"' 'lets the gate ask an abstract question instead of naming what would be lost'
need 'Last modified' 'does not show how recent the destination content is'

# --force is consent, not a bypass of the copy.
need '`--force` proceeds, and still backs up' 'does not keep the backup under --force'
need 'never "skip the safety net"' \
  'does not say what --force means -- tying the backup to the flag removes it from the runs most likely to need it'

# The step scrolls away long before the clone ends.
need 'Backup      ~/.wp-clone-backups' 'the clone summary does not carry the backup path'
need 'client-demo-20260919T161145Z-pre-clone/' 'the clone summary shows the old .sql path instead of the backup folder'
need 'omit this block entirely when the destination was empty' \
  'does not keep the summary quiet when nothing was replaced'

# The flag has to be parseable, or the gate can never be passed.
grep -Fq '| `--force` |' "$f" || fail "$f does not document --force in the argument table"

echo "PASS: both write paths reach the destination gate before writing, and it backs up first"
