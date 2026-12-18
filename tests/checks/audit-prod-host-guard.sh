#!/usr/bin/env bash
# One security-agent run sent a single curl straight to production: it was inside the
# fail2ban/CrowdSec window the gate exists to protect, and nothing in the tooling could say no.
# `prod-gate.sh --check-url <url>` is the guard for any request that is not wrapped: exit 6 and
# nothing sent when the URL is the manifest's production host (environments role prod, or
# audit.last_answers.production_url, or WP_AUDIT_PROD_HOST) and the call is not inside the gate.
# The prompts say it with a negative example. Behavior check, no network.
set -euo pipefail
. "$(dirname "$0")/../lib/assert.sh"
cd "$(dirname "$0")/../.." || exit 1
require_tool node
gate=bin/prod-gate.sh
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
printf '127.0.0.1 dev.local.test\n' > "$tmp/hosts"; export WP_HOSTS_FILE="$tmp/hosts"
mkdir "$tmp/a" "$tmp/b" "$tmp/c"
echo '{"environments":{"production":{"role":"prod","url":"https://Shop.Example.org"},"stage":{"role":"staging","url":"https://stage.example.org"}}}' > "$tmp/a/.wp-create.json"
echo '{"audit":{"last_answers":{"production_url":"https://live.example.net/"}}}' > "$tmp/b/.wp-create.json"
echo '{}' > "$tmp/c/.wp-create.json"
code() { local rc=0; "$gate" "$@" >"$tmp/out" 2>"$tmp/err" || rc=$?; echo "$rc"; }

[ "$(code --site-root "$tmp/a" --check-url https://shop.example.org/readme.html)" = 6 ] || fail "a bare request to the manifest's prod host was not refused"
grep -Fq 'UNGATED' "$tmp/err" && grep -Fq 'prod-gate.sh' "$tmp/err" || fail "the refusal does not name the gate"
[ "$(code --site-root "$tmp/a" --check-url http://www.SHOP.example.org:8080/x?y=1)" = 6 ] || fail "scheme, case, www and port must not hide the prod host"
[ "$(code --site-root "$tmp/a" --check-url https://stage.example.org/)" = 0 ] || fail "a staging host was refused"
[ "$(code --site-root "$tmp/b" --check-url https://live.example.net/wp-json/)" = 6 ] || fail "audit.last_answers.production_url was not read"
[ "$(code --site-root "$tmp/c" --check-url https://shop.example.org/)" = 1 ] || fail "no known production host must not pass silently"
grep -Fq 'no production host known' "$tmp/err" || fail "the unknown-production case does not say why"
[ "$(code --site-root "$tmp/nowhere" --check-url https://shop.example.org/)" = 1 ] || fail "a missing manifest must not pass silently"
[ "$(code --site-root "$tmp/c" --allow-unknown --check-url https://shop.example.org/)" = 0 ] || fail "--allow-unknown did not accept the unknown case"
[ "$(code --site-root "$tmp/a" --check-url https://third.example.com/)" = 0 ] || fail "a known prod host must let other hosts through"
[ "$(code --site-root "$tmp/a" --check-url http://dev.local.test/)" = 0 ] || fail "a development host was refused"
[ "$(WP_AUDIT_PROD_HOST=one.example.io,two.example.io code --site-root "$tmp/c" --check-url https://two.example.io/)" = 6 ] || fail "WP_AUDIT_PROD_HOST was not read"
[ "$(code --site-root "$tmp/c" --prod-host https://three.example.io --check-url https://three.example.io/)" = 6 ] || fail "--prod-host was not read"
[ "$(WP_AUDIT_GATE_HELD=shop.example.org code --site-root "$tmp/a" --check-url https://shop.example.org/x)" = 0 ] || fail "a call inside the gate was refused"
[ "$(WP_AUDIT_GATE_HELD=other.example.org code --site-root "$tmp/a" --check-url https://shop.example.org/x)" = 6 ] || fail "the gate held for another host let this one through"
[ "$(code --check-url)" = 1 ] || fail "--check-url with no URL is a usage error"
# Through the real gate the guard passes: the gate exports the host it holds to its command.
command -v flock >/dev/null 2>&1 && {
  rc=0; WP_AUDIT_GATE_DIR="$tmp/gate" "$gate" --delay 0 --dir "$tmp/gate" shop.example.org -- "$gate" --site-root "$tmp/a" --check-url https://shop.example.org/x >/dev/null 2>&1 || rc=$?
  [ "$rc" = 0 ] || fail "--check-url inside a gated command exited $rc"
}
# Nothing sent, nothing locked: the guard leaves no state.
[ ! -e "$tmp/gate/shop.example.org.blocked" ] || fail "the guard marked a host blocked"

# The prompts: the rule, the negative example, the guard.
need_token agents/wp-audit-security.md '--check-url' "the security agent does not use the guard"
need_token agents/wp-audit-security.md 'typed directly' "the security agent has no negative example"
need_token skills/wp-audit-standards/SKILL.md '--check-url' "the shared network rule does not name the guard"
need_token skills/wp-audit-standards/SKILL.md 'No request to the production host goes out any other way' "the shared rule does not forbid ungated requests"
need_token skills/wp-audit-run/references/dispatch.md '--check-url' "the dispatch prompt does not hand agents the guard"
echo PASS
