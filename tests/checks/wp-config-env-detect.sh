#!/usr/bin/env bash
# The manifest had no `environments` entry although the site's sync tool knows production, and
# a stored clone-only re-audit answer was reused after the site went live. adopt/refresh/drift
# now propose the environment (never writing it, never reading a token), and the re-audit reuse
# step invalidates `clone_only: true` once a prod environment is recorded.
set -euo pipefail
cd "$(dirname "$0")/../.."
. tests/lib/assert.sh
cfg="node $PWD/bin/wp-config.mjs"
tmp=$(mktemp -d); export WP_BUILDER_BACKUP_DIR="$tmp/backups"; trap 'rm -rf "$tmp"' EXIT
site="$tmp/site"
mkdir -p "$tmp/bin" "$site/wp-content/themes/custom" "$site/wp-content/plugins/ix-wp-envsync" "$site/wp-content/plugins/own-a"
touch "$site/wp-load.php" "$site/wp-config.php"
plug() { printf '{"file":"%s/%s.php","slug":"%s","name":"%s","update_uri":"","active":true,"known_to_updater":false,"path":"wp-content/plugins/%s"}' "$1" "$1" "$1" "$1" "$1"; }
printf '{"home":"https://x.test","blogname":"X","locale":"en_US","pll_default":null,"pll_languages":[],"multisite":false,"php":"8.2.1","wp":"6.8","stylesheet":"custom","template":"custom","theme_path":"wp-content/themes/custom","parent_path":null,"theme_known_to_updater":false,"parent_known_to_updater":null,"plugins":[%s,%s],"mu_plugins":[],"mu_path":"wp-content/mu-plugins"}' "$(plug ix-wp-envsync)" "$(plug own-a)" >"$tmp/probe.json"
# The fake site: the probe for a plain eval, and for the ixes_envs eval either the real PHP filter
# run against stub get_option/wp_json_encode (when php exists) or its canned output. The stub
# option holds a token and a password that the filter must never let out.
cat >"$tmp/bin/wp" <<SH
#!/usr/bin/env bash
case "\$*" in
  *ixes_envs*)
    if command -v php >/dev/null 2>&1; then
      php -r 'function get_option(\$n){return [
        "prod"=>["name"=>"prod","url"=>"https://shop.example.test","token"=>"SECRETO-XYZ","password"=>"SECRETO-PW"],
        "qa"=>["name"=>"qa","url"=>"https://qa.example.test","secret"=>"SECRETO-XYZ"],
        "bad"=>["name"=>"bad;touch x","url"=>"https://evil.example.test/;id","token"=>"SECRETO-XYZ"],
        "basic"=>["name"=>"basic","url"=>"https://user:SECRETO-BA@stage.example.test"]];}
        function wp_json_encode(\$x){return json_encode(\$x);}
        '"\${@: -1}"
    else
      printf '<<WPCB-ENVS>>[{"name":"prod","url":"https://shop.example.test","role":null},{"name":"qa","url":"https://qa.example.test","role":null},{"name":"bad;touch x","url":"https://evil.example.test/;id","role":null}]<<END-WPCB-ENVS>>\n'
    fi ;;
  *) printf '<<WPCB-PROBE>>'; cat "$tmp/probe.json"; printf '<<END-WPCB-PROBE>>\n' ;;
esac
SH
chmod +x "$tmp/bin/wp"; export PATH="$tmp/bin:$PATH"
jq_() { node -e "const j=JSON.parse(require('fs').readFileSync(0,'utf8'));const v=($1);console.log(typeof v==='string'?v:JSON.stringify(v))"; }

# 1. adopt proposes, never writes; the dry run lists them as data.
out=$($cfg adopt "$site" --dry-run --json)
[ "$(jq_ 'j.environments_proposed.map(e=>e.name+":"+e.role).join()' <<<"$out")" = prod:prod,qa:null ] || fail "adopt --dry-run did not propose the environments (prod as prod, qa with no role)"
[ "$(jq_ 'j.manifest.environments===undefined' <<<"$out")" = true ] || fail "adopt wrote environments without being asked"
$cfg adopt "$site" >"$tmp/adopt.out" || fail "adopt failed"
need_token "$tmp/adopt.out" '--name=prod --role=prod --url=https://shop.example.test' "adopt does not print the env-set command for prod"
need_token "$tmp/adopt.out" 'skipped 2 IX WP EnvSync environment(s): unsafe value' "an unsafe environment was not reported as skipped"
if grep -F -e 'touch' -e 'evil' "$tmp/adopt.out" >/dev/null; then fail "an unsafe environment value was echoed"; fi
need_token "$tmp/adopt.out" 'role unknown' "adopt does not ask for the role of an unnamed environment"
[ "$(jq_ 'j.environments===undefined' <"$site/.wp-create.json")" = true ] || fail "adopt wrote environments silently"

# 2. refresh and drift report it too; env-detect prints only that; none of them writes.
$cfg drift "$site" >"$tmp/drift.out" || fail "drift exit code changed by an environment proposal"
need_token "$tmp/drift.out" 'IX WP EnvSync lists environment "prod"' "drift does not report the missing environment"
$cfg env-detect "$site" >"$tmp/detect.out" || fail "env-detect failed"
need_token "$tmp/detect.out" '--name=qa' "env-detect does not list the unnamed environment"
[ "$(jq_ 'j.environments===undefined' <"$site/.wp-create.json")" = true ] || fail "a detect command wrote environments"

# 3. Once recorded, the environment is no longer proposed; a token-looking word never appears.
for url in 'https://u:p@stage.example.test' 'https://stage.example.test/?token=t'; do
  if $cfg env-set "$site" --name=stage --role=staging --url="$url" >/dev/null 2>&1; then fail "env-set stored a url with a credential: $url"; fi
done
$cfg env-set "$site" --name=prod --role=prod --url=https://shop.example.test --sync=envsync --transport=https >/dev/null || fail "env-set failed"
$cfg env-detect "$site" >"$tmp/detect2.out"
if grep -F -e '--name=prod' "$tmp/detect2.out" >/dev/null; then fail "a recorded environment is proposed again"; fi
if grep -F 'SECRETO' "$tmp"/*.out >/dev/null; then fail "a stored secret left the site"; fi
if grep -iE 'token|secret' "$tmp/adopt.out" "$tmp/drift.out" "$tmp/detect.out" >/dev/null; then fail "a credential word reached the output"; fi

# 3b. A repo with credentials, or a newline in repo/install, is refused; the scp form is fine.
$cfg adopt "$site" --replace >/dev/null 2>&1 || fail "re-adopt failed"
setext() { node -e "const f=process.argv[1],j=JSON.parse(require('fs').readFileSync(f));j.code_scope.editable=j.code_scope.editable.filter(x=>x!=='wp-content/plugins/own-a');j.code_scope.external=[Object.assign({path:'wp-content/plugins/own-a'},JSON.parse(process.argv[2]))];require('fs').writeFileSync(f,JSON.stringify(j))" "$site/.wp-create.json" "$1"; }
setext '{"repo":"git@example.test:org/own-a.git"}'
$cfg render-context "$site" >/dev/null || fail "render-context failed"
$cfg validate "$site" >/dev/null 2>&1 || fail "the scp form of a repo was refused"
setext '{"repo":"https://user:pw@example.test/org/own-a.git"}'
if $cfg validate "$site" >/dev/null 2>&1; then fail "a repo with embedded credentials validated"; fi
setext '{"repo":"https://example.test/a\nINJECT"}'
if $cfg validate "$site" >/dev/null 2>&1; then fail "a newline in repo validated"; fi
setext '{"install":"a\nb"}'
if $cfg validate "$site" >/dev/null 2>&1; then fail "a newline in install validated"; fi

# 4. The re-audit reuse step.
need_token skills/wp-audit-run/references/re-audit.md 'clone_only: true' 'the reuse step does not name the stored clone-only answer'
need_token skills/wp-audit-run/references/re-audit.md 'invalidated when `environments` has a `role: "prod"` entry' 'the reuse step does not invalidate clone-only answers once prod is recorded'
need_token skills/wp-audit-run/references/re-audit.md 'offered as the production URL' 'the reuse step does not offer the production URL'
need_token commands/wp-adopt.md 'environments_proposed' 'wp-adopt.md does not document the environment detection'
echo "ok: environments detection"
