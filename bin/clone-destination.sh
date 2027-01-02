#!/usr/bin/env bash
# clone-destination.sh <project-path> [--wrapper "<cmd>"] [--db-only]
#
# What would /wp-clone replace here? Step 1.5 of the command asks before every import. It was
# `wp db tables --format=count || echo 0`, and that command takes no `count`: it failed on every
# site, the fallback said 0, and a destination full of work was imported over as if empty.
#
# Read-only. Prints `destination: empty|fresh|occupied (<counts>)`.
#   empty     no wp-config.php, no such database, or no table in it, and no uploads. WP-CLI says
#             so, not the host: in a container wp-config.php can live in a volume nobody sees here
#   fresh     tables, holding only what /wp-create leaves: no content beyond the untouched
#             defaults of WordPress, Contact Form 7 and WooCommerce, one user, no uploads
#   occupied  anything else, tables of something that is not this WordPress included
# Settings are not counted, so a fresh destination is backed up too before the import.
#
# --db-only  do not count uploads (this clone already copied its own there)
# --wrapper  the WP-CLI wrapper, else the manifest's wp_cli.wrapper
#
# Exit: 0 empty or fresh; 10 occupied; 2 could not measure, which is never "empty"; 64 usage.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
usage() { echo "usage: clone-destination.sh <project-path> [--wrapper \"<cmd>\"] [--db-only]" >&2; exit 64; }
[ $# -ge 1 ] || usage
project=$1; shift
wrapper="" db_only=0
while [ $# -gt 0 ]; do
  case "$1" in
    --wrapper) [ $# -ge 2 ] || usage; wrapper=$2; shift 2 ;;
    --db-only) db_only=1; shift ;;
    *) usage ;;
  esac
done
unmeasured() { echo "clone-destination: $*; the destination is not known to be empty, do not import" >&2; exit 2; }

uploads=0
if [ "$db_only" = 0 ] && [ -e "$project/wp-content/uploads" ]; then
  # Plugins write their own placeholders and guard files; those are nobody's work.
  uploads=$(find -L "$project/wp-content/uploads" -type f ! -name 'woocommerce-placeholder*' \
    ! -name index.html ! -name index.php ! -name .htaccess -print0 | tr -cd '\0' | wc -c | tr -d ' ') \
    || unmeasured "wp-content/uploads cannot be read whole"
fi
verdict() {
  echo "destination: $1 ($2, $uploads uploaded files)"
  [ "$1" != occupied ] || exit 10
  exit 0
}
no_tables() { [ "$uploads" = 0 ] || verdict occupied "$1"; verdict empty "$1"; }

[ -d "$project" ] || no_tables "no such directory"
root=$(cd "$project" && pwd -P)
if [ -z "$wrapper" ]; then
  # Nothing has set this directory up yet: no manifest, no wrapper, no wp-config.php.
  # WordPress also reads it from the parent, unless the parent is a site of its own.
  [ -e "$root/.wp-create.json" ] || [ -e "$root/wp-config.php" ] \
    || { [ -e "$root/../wp-config.php" ] && [ ! -e "$root/../wp-settings.php" ]; } || no_tables "no wp-config.php"
  wrapper=$(node "$here/wp-config.mjs" get "$root" wp_cli.wrapper 2>/dev/null) \
    || unmeasured "cannot read wp_cli.wrapper from $root/.wp-create.json (pass --wrapper)"
fi
cd "$root"
err=$(mktemp); trap 'rm -f "$err"' EXIT
# The SQL travels as an argument: the wrapper is a shell string, the query never is.
query() { bash -c "$wrapper"' db query "$1" --skip-column-names' _ "$1" 2>"$err"; }

if ! tables=$(query 'SHOW TABLES'); then
  # 1049: the server answered, and this database does not exist yet.
  if grep >/dev/null -cE '1049|Unknown database' "$err"; then no_tables "no database"; fi
  if grep >/dev/null -cE "'wp-config.php' not found|not seem to be a WordPress install" "$err"; then no_tables "no wp-config.php"; fi
  unmeasured "the database did not answer ($(grep -v '^[[:space:]]*$' "$err" | tail -n 1 || true))"
fi
[ -n "$tables" ] || no_tables "no tables"
n=$(wc -l <<< "$tables" | tr -d ' ')
p=$(bash -c "$wrapper config get table_prefix" 2>/dev/null) || unmeasured "cannot read table_prefix"
case "$p" in ''|*[!A-Za-z0-9_]*) unmeasured "table_prefix reads as '$p'" ;; esac
for t in posts options users; do
  grep >/dev/null -cxF "$p$t" <<< "$tables" || verdict occupied "$n tables, and no ${p}$t: not an install of this wp-config.php"
done

# An untouched default was never modified after it was created.
posts=$(query "SELECT COUNT(*) FROM ${p}posts p WHERE p.post_type <> 'revision' AND p.post_status <> 'auto-draft' AND NOT (
  p.post_type IN ('wp_global_styles', 'wp_navigation')
  OR (p.post_modified = p.post_date AND (
    (p.ID IN (1, 2) AND p.post_name IN ('hello-world', 'sample-page'))
    OR (p.post_type = 'page' AND p.post_status = 'draft' AND p.post_name = 'privacy-policy')
    OR (p.post_type = 'wpcf7_contact_form' AND p.ID = (SELECT MIN(f.ID) FROM ${p}posts f WHERE f.post_type = 'wpcf7_contact_form'))
    OR (p.post_type = 'page' AND p.ID IN (SELECT o.option_value FROM ${p}options o WHERE o.option_name LIKE 'woocommerce\\_%\\_page\\_id'))
    OR (p.post_type = 'attachment' AND p.post_name LIKE 'woocommerce-placeholder%'))))") \
  || unmeasured "could not count the content"
users=$(query "SELECT COUNT(*) FROM ${p}users") || unmeasured "could not count the users"
case "$posts$users" in ''|*[!0-9]*) unmeasured "the counts read as '$posts' and '$users'" ;; esac
counts="$n tables, $posts pieces of content, $users users"
if [ "$posts" -gt 0 ] || [ "$users" -gt 1 ] || [ "$uploads" -gt 0 ]; then verdict occupied "$counts"; fi
verdict fresh "$counts"
