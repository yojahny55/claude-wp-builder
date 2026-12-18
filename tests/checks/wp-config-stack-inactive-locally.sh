#!/usr/bin/env bash
# A security plugin kept off on a local copy but active in production used to leave
# stack.security at "none", so an audit offered to install a second one. keep-inactive and
# refresh now record the concern as owned (stack.security) and as `stack_inactive_locally`,
# and the audit contracts treat that as "measure on production", not absent and not N/A.
set -euo pipefail
cd "$(dirname "$0")/../.."
. tests/lib/assert.sh
cfg="node $PWD/bin/wp-config.mjs"
tmp=$(mktemp -d); export WP_BUILDER_BACKUP_DIR="$tmp/backups"; trap 'rm -rf "$tmp"' EXIT
site="$tmp/site"
mkdir -p "$tmp/bin" "$site/wp-content/themes/custom" "$site/wp-content/plugins/own-a" "$site/wp-content/plugins/all-in-one-wp-security-and-firewall"
touch "$site/wp-load.php" "$site/wp-config.php"
plug() { printf '{"file":"%s/%s.php","slug":"%s","name":"%s","update_uri":"","active":%s,"known_to_updater":%s,"path":"wp-content/plugins/%s"}' "$1" "$1" "$1" "$1" "$2" "$3" "$1"; }
mkprobe() {
  printf '{"home":"https://x.test","blogname":"X","locale":"en_US","pll_default":null,"pll_languages":[],"multisite":false,"php":"8.2.1","wp":"6.8","stylesheet":"custom","template":"custom","theme_path":"wp-content/themes/custom","parent_path":null,"theme_known_to_updater":false,"parent_known_to_updater":null,"plugins":[%s],"mu_plugins":[],"mu_path":"wp-content/mu-plugins"}' "$1" >"$tmp/probe.json"
}
cat >"$tmp/bin/wp" <<SH
#!/usr/bin/env bash
printf '<<WPCB-PROBE>>'; cat "$tmp/probe.json"; printf '<<END-WPCB-PROBE>>\n'
SH
chmod +x "$tmp/bin/wp"; export PATH="$tmp/bin:$PATH"
jq_() { node -e "const j=JSON.parse(require('fs').readFileSync(0,'utf8'));const v=($1);console.log(typeof v==='string'?v:JSON.stringify(v))"; }
aios="$(plug all-in-one-wp-security-and-firewall false true)"

# 1. Adopted on the local copy, AIOS off: nothing owns security yet.
mkprobe "$(plug own-a true false),$aios"
$cfg adopt "$site" >/dev/null || fail "adopt failed"
[ "$(jq_ 'j.stack.security' <"$site/.wp-create.json")" = none ] || fail "expected the unmarked inactive plugin to read as none"

# 2. keep-inactive feeds the stack and marks the key.
$cfg keep-inactive "$site" all-in-one-wp-security-and-firewall >/dev/null || fail "keep-inactive failed"
[ "$(jq_ 'j.stack.security' <"$site/.wp-create.json")" = aios ] || fail "keep-inactive did not record the plugin in the stack"
[ "$(jq_ 'j.stack_inactive_locally' <"$site/.wp-create.json")" = '["security"]' ] || fail "stack_inactive_locally not recorded"
$cfg validate "$site" >/dev/null || fail "validate after keep-inactive"
need_token "$site/.claude/CLAUDE.md" 'security=aios (inactive locally)' "the generated block does not say the plugin is inactive locally"

# 3. refresh keeps it, and drops the mark when the plugin is active again.
$cfg refresh "$site" >/dev/null || fail "refresh failed"
[ "$(jq_ 'j.stack_inactive_locally' <"$site/.wp-create.json")" = '["security"]' ] || fail "refresh lost stack_inactive_locally"
mkprobe "$(plug own-a true false),$(plug all-in-one-wp-security-and-firewall true true)"
$cfg refresh "$site" >/dev/null || fail "refresh with the plugin active failed"
[ "$(jq_ 'j.stack_inactive_locally===undefined' <"$site/.wp-create.json")" = true ] || fail "the mark stayed after the plugin became active"
[ "$(jq_ 'j.stack.security' <"$site/.wp-create.json")" = aios ] || fail "the stack lost the active plugin"

# 4. Validation: a key with no plugin behind it is an error; a re-adoption recomputes it.
mkprobe "$(plug own-a true false),$aios"
$cfg keep-inactive "$site" all-in-one-wp-security-and-firewall >/dev/null
$cfg adopt "$site" --replace >/dev/null || fail "re-adopt failed"
[ "$(jq_ 'j.stack_inactive_locally' <"$site/.wp-create.json")" = '["security"]' ] || fail "re-adoption dropped stack_inactive_locally"
node -e "const f=process.argv[1],j=JSON.parse(require('fs').readFileSync(f));j.stack.security='none';require('fs').writeFileSync(f,JSON.stringify(j))" "$site/.wp-create.json"
if $cfg validate "$site" >/dev/null 2>&1; then fail "stack_inactive_locally over stack none validated"; fi

# 5. The contracts that branch on stack.security.
need_token agents/wp-audit-security.md 'stack_inactive_locally' 'the security auditor does not know the inactive-locally state'
need_token agents/wp-audit-aios.md 'stack_inactive_locally' 'the AIOS agent would install a plugin that is off on purpose'
need_token commands/wp-audit.md 'stack_inactive_locally' 'Step 5 does not skip the posture prompt for an inactive plugin'
need_token skills/wp-audit-run/references/adopted-site.md 'measure on production' 'adopted-site.md does not describe the inactive-locally state'
echo "ok: stack_inactive_locally"
