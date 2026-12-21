#!/usr/bin/env bash
# /wp-update listed plugin updates once, before core. A plugin version that requires a newer
# core than the installed one is hidden from `wp plugin list --update=available`, so it showed
# `none`, the plugin pass ran, core moved afterwards, and wp-admin then offered an update the
# run never saw (Flamingo 2.7.0 needs WordPress 7.2). The command must find those plugins in
# the preflight, list them again after any core change, and report the ones still waiting.
set -euo pipefail
cd "$(dirname "$0")/../.."
. tests/lib/assert.sh
f=commands/wp-update.md

need_token "$f" 'plugin list --update=none' "$f does not look for plugins whose update is hidden"
need_token "$f" 'api.wordpress.org/plugins/info/1.0/' "$f does not ask the plugin directory for the latest version"
need_token "$f" 'requires_php' "$f does not report the PHP a held-back plugin needs"
need_token "$f" '**Second pass after core moves.**' "$f lost the plugin pass that runs again after core changes"
need_token "$f" '**waiting for core**' "$f does not report plugins waiting for core"

# The second pass sits after the core step and after the first plugin pass, not in the preflight.
core_line=$(grep -nF '**Core when the site locale has no package yet.**' "$f" | cut -d: -f1)
first_line=$(grep -nF "Use \`--all --exclude=<csv>\`" "$f" | cut -d: -f1)
pass_line=$(grep -nF '**Second pass after core moves.**' "$f" | cut -d: -f1)
[ -n "$core_line" ] && [ -n "$pass_line" ] && [ "$pass_line" -gt "$core_line" ] \
  || fail "$f: the second pass must come after the core update step"
[ -n "$first_line" ] && [ "$pass_line" -gt "$first_line" ] \
  || fail "$f: the second pass must come after the first plugin pass"

echo PASS
