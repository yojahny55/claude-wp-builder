#!/usr/bin/env bash
# bin/deploy.mjs reads the site with one PHP probe, which the fake WP-CLI of wp-deploy.sh never
# runs. Here it reads a real store that is isolated and anonymized the way /wp-clone and
# /wp-anonymize do it, and each thing they change must be named from the real option ids. A
# plain option, a WooCommerce email's settings and an ordinary customer must not be.
#
# SKIPs unless WP_FIXTURE=1, like the other fixture-backed checks.
set -euo pipefail
. "$(dirname "$0")/../lib/assert.sh"
cd "$(dirname "$0")/../.." || exit 1

[ "${WP_FIXTURE:-0}" = 1 ] || skip "set WP_FIXTURE=1 to provision a disposable WordPress and run this"
require_tool php node

prov=tests/fixtures/wp/provision.sh
DIR=""
PROJ=$(mktemp -d)
cleanup() {
  status=$?
  [ -n "$DIR" ] && bash "$prov" --teardown "$DIR" >/dev/null 2>&1 || true
  rm -rf "${PROJ:?}"
  exit $status
}
trap cleanup EXIT INT TERM

env_out=$(WP_FIXTURE_STORE=1 bash "$prov") || fail "could not provision a store fixture"
DIR=$(printf '%s\n' "$env_out" | sed -n "s/^export WP_FIXTURE_DIR='\(.*\)'$/\1/p")
[ -n "$DIR" ] || fail "the provisioner printed no WP_FIXTURE_DIR"
WP="wp --path=$DIR --allow-root"

printf '{"project":{"slug":"fix"},"wp_cli":{"wrapper":"%s"},"environments":{"staging":{"role":"staging","url":"https://stage.example.com"}}}' "$WP" > "$PROJ/.wp-create.json"
$WP option update woocommerce_stripe_settings '{"enabled":"yes","testmode":"no"}' --format=json --quiet
$WP option update woocommerce_new_order_settings '{"enabled":"yes"}' --format=json --quiet
$WP option update woocommerce_coming_soon yes --quiet
$WP option update blog_public 0 --quiet
$WP option patch update woocommerce_stripe_settings enabled no --quiet
$WP plugin deactivate woocommerce-gateway-stripe --quiet
$WP user create jane jane@customer.example --role=customer --porcelain >/dev/null

# plan <option name>...: an EnvSync plan that pushes those options, by their real ids
plan() {
  local names ids
  names=$(printf "'%s'," "$@"); ids=$($WP db query "SELECT option_id FROM wp_options WHERE option_name IN (${names%,})" --skip-column-names | tr '\n' ' ')
  [ "$(wc -w <<<"$ids")" -eq "$#" ] || fail "the fixture lacks one of: $*"
  P=$PROJ/plan-staging-20260101-000001.json
  node -e '
    const [f, rf, ids] = process.argv.slice(1); const push = ids.trim().split(/\s+/);
    require("fs").writeFileSync(f, JSON.stringify({ env: "staging", created: 1, files: { push: [], delete: [] } }));
    require("fs").writeFileSync(rf, JSON.stringify({ schema: 1, env: "staging", url: "https://stage.example.com", created: 1, direction: "push",
      first_deploy: false, scope: "db", summary: {}, plugins: [], tables: [{ name: "wp_options", push: push.length, insert: 0, delete: 0, ids: { push } }] }));' \
    "$P" "$PROJ/report-diff-staging-20260101-000001.json" "$ids"
}
check() { # check <exit>, output in $out
  local rc=0
  out=$(node bin/deploy.mjs check "$PROJ" --env staging --plan "$P" 2>&1) || rc=$?
  [ "$rc" = "$1" ] || fail "check exited $rc, want $1: $out"
}
has() { case "$out" in *"$1"*) ;; *) fail "check did not say: $1 -- $out" ;; esac; }

plan blog_public woocommerce_stripe_settings woocommerce_coming_soon; check 1
for o in blog_public woocommerce_stripe_settings woocommerce_coming_soon; do has "$o"; done
has 'indexing off'
plan blogname woocommerce_new_order_settings; check 0
has 'pass settings'; has 'no anonymized record on this site'

ID=$($WP user get jane --field=ID)
$WP db query "UPDATE wp_users SET user_email = 'customer$ID@example.invalid' WHERE ID = $ID" --quiet
check 1; has 'fail customers: 2 database row(s) would leave a site with 1 anonymized record(s)'
$WP db query "UPDATE wp_users SET user_email = 'jane@customer.example' WHERE ID = $ID" --quiet
$WP eval '$o = wc_create_order(); $o->set_billing_email( "customer9@example.invalid" ); $o->save();'
check 1; has 'fail customers'

echo "PASS: the probe names what a clone changed in a real store, and nothing else"
