#!/usr/bin/env bash
# /wp-update: updating a store by hand lost time to the same traps. `tar --exclude` placed
# after the operands silently excludes nothing (wp-config.php landed in the backup);
# premium plugins licensed to the production domain fail with "Unauthorized" and the easy
# fix is to bypass the licence; and updates on a clone can re-enable mail or gateways.
# A later pass added: a core release whose locale package lags, vendor updates that only wp-admin
# shows, long SSH runs, and items silently dropped from "update everything".
# Then: `language plugin update --all` only refreshes installed packs, so a plugin whose
# site-locale pack was never installed stayed untranslated while WP-CLI said "up to date"
# and wp-admin still listed it; the command must install what wp_get_translation_updates() returns.
# The command must keep each of those in its wording, and the old wrong forms must stay out.
set -euo pipefail
cd "$(dirname "$0")/../.."
fail() { echo "FAIL: $*"; exit 1; }
c=commands/wp-update.md
[ -f "$c" ] || fail "$c missing"

for s in 'db export' 'wp-config.php' 'must come **before** the operands' 'core update-db' \
  '--format=csv' 'Unauthorized' 'Never try to work around' 'version skew' 'wc update' \
  'elementor update db' 'elementor flush-css' 'debug.log' 'shopper-flow regression suite' 'retry that one section once' \
  'grep -vEc' 'pre_wp_mail' 'regression:compare' 'Live gateway keys stop a clone' 'explicit confirmation' 'maintenance window' 'Rollback' 'parent of an active child theme' 'outside the docroot' 'Invalid field: parent' 'Can the web server write' 'PCLZIP_ERR_BAD_FORMAT' 'Plugins bundled with a theme' "! -name wp-config.php" 'Never drop an item from the approved set' 'never chained with `&&`' 'run_in_background' 'no <locale> package' 'Updates only wp-admin can see' 'admin-only' 'language plugin update --all' 'never installs a missing pack' 'Language_Pack_Upgrader' 'wp_get_translation_updates()' 'pending=0' 'pending=unknown'; do
  grep -Fq -- "$s" "$c" || fail "$c lost: $s"
done

# The missing-pack install runs after the --all refreshes, not instead of them.
r=$(grep -nF 'language plugin update --all' "$c" | sed -n 1p | cut -d: -f1 || true)
i=$(grep -nF 'Language_Pack_Upgrader' "$c" | sed -n 1p | cut -d: -f1 || true)
[ -n "$r" ] && [ -n "$i" ] && [ "$r" -lt "$i" ] || fail "missing-pack install must follow the language update --all step"
! grep -Eq 'language plugin install [^`]*--force' "$c" || fail "$c recommends language plugin install --force, a flag WP-CLI does not have"

# Step order: backup before update, clone check before report.
b=$(grep -n '^## Step 2: Backup' "$c" | cut -d: -f1 || true)
u=$(grep -n '^## Step 3: Update' "$c" | cut -d: -f1 || true)
[ -n "$b" ] && [ -n "$u" ] && [ "$b" -lt "$u" ] || fail "backup step must precede update step"

# The exclude flag sits before the operands in the core tarball line.
line=$(grep -F 'core.tar.gz' "$c" | grep -F 'tar -czf' | sed -n 1p || true)
case "$line" in *--exclude=wp-config.php*-C*) ;; *) fail "tar --exclude must precede the operands";; esac

# Wrong forms stay out.
! grep -Eq 'tar [^|]*wp-admin[^|]* --exclude' "$c" || fail "tar --exclude after operands"
! grep -Eqi 'bypass the licen[cs]e|crack' <(grep -vF 'Never try to work around' "$c" | grep -vF 'no cracked zips') \
  || fail "command suggests bypassing licensing"
! grep -Eq '\$WP core update *(&&|;|\|\|)' "$c" || fail "core update chained to the next command"
grep -Fq -- 'curl -sf --max-time 30' "$c" || fail "locale check must fail loudly on network errors"
grep -Fq -- 'API unreachable' "$c" || fail "locale check must tell a network error from no package"
! grep -Eq 'CLAUDE_PLUGIN_ROOT\}?/?\.\./' "$c" || fail "relative plugin path"

# A bundled-plugin zip never downgrades an installed plugin.
grep -Fq 'only when its version is' "$c" || fail "bundled zip install not gated on higher version"
grep -Fq 'would downgrade it' "$c" || fail "bundled zip downgrade warning missing"

# Wired into docs.
for d in README.md docs/commands.md docs/workflows.md; do
  grep -Fq '/wp-update' "$d" || fail "$d lacks /wp-update"
done
grep -Fq "/wp-update" CHANGELOG.md || fail "changelog entry missing"
echo PASS
