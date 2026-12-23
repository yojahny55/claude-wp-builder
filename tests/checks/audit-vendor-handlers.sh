#!/usr/bin/env bash
# On an adopted site "pattern hits in read-only code are not findings", and a first pass used that
# rule to leave out AJAX actions of a vendor plugin that any customer could call. SEC-051 asks who
# can call a handler and what it changes. This pins its contract, and runs the script that lists
# the handlers against a stubbed hook table. It also pins the WARNING of SEC-040 on a clone, which
# the severity ceiling asked for and the check's own text denied.
set -euo pipefail
. "$(dirname "$0")/../lib/assert.sh"
cd "$(dirname "$0")/../.." || exit 1

sec=agents/wp-audit-security.md
ref=skills/wp-audit-standards/references/sec-procedures-vendor-handlers.md
ad=skills/wp-audit-run/references/adopted-site.md
key=skills/wp-audit-standards/references/sec-procedures-gateway-credentials.md

need_token "$sec" '| SEC-051 |' "SEC-051 is not tabulated in $sec, so no run executes it"
need_token "$sec" 'references/sec-procedures-vendor-handlers.md' "$sec does not send SEC-051 to its procedure"
need_token "$sec" 'A vendor handler a visitor or a customer can use is a finding.' "$sec lets the vendor-notes rule silence a reachable handler"
need_token "$ad" '(SEC-051)' "$ad does not list SEC-051 among the checks that apply to read-only code"
need_token skills/wp-audit-run/references/dispatch.md 'SEC-051' "the dispatch does not name SEC-051 as an owned surface"
need_token skills/wp-audit-run/references/dispatch.md 'SEC-051 runs in the read-only shards' "the dispatch does not say which shard runs SEC-051"
need_token "$ref" 'path of your surface' "$ref makes every shard read the handlers of all of them"
need_token "$ref" 'scripts/list-request-handlers.php' "$ref does not list the handlers with the script"
need_token "$ref" 'define("WP_ADMIN",true);define("DOING_AJAX",true);' "$ref drops the constants, so handlers behind is_admin() are missing"
need_token "$ref" 'A nonce is not a permission.' "$ref lets a public nonce count as a guard"
need_token "$ref" 'A callback with a' "$ref does not look for a guard in the child theme"
need_token "$ref" 'Never call the' "$ref lets an agent call a handler that writes"
need_token "$ref" 'Never edit the vendor file' "$ref lost the rule for read-only code"
need_token "$ref" 'SEC-051 is `UNMEASURED`' "$ref lets a failed listing read as a pass"

need_token "$sec" 'CRITICAL (WARNING on a local clone)' "$sec rates SEC-040 CRITICAL on a clone"
need_token "$key" '`WARNING` on a local clone' "$key rates SEC-040 CRITICAL on a clone"

require_tool php
php tests/checks/lib/request-handlers-behavior.php || fail "list-request-handlers.php lists the wrong handlers (above)"
echo PASS
