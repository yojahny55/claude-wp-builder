#!/usr/bin/env bash
# code_scope.external: own plugins maintained in another repo and copied into the site are
# neither vendor code nor edited in place. The key is optional (an old manifest validates
# unchanged), entries are a path or { path, repo, install }, a path in two lists is an error,
# `code-scope` places a path by hand, refresh keeps it and the audit contracts say what to do.
set -euo pipefail
cd "$(dirname "$0")/../.."
. tests/lib/assert.sh
cfg="node $PWD/bin/wp-config.mjs"
tmp=$(mktemp -d); export WP_BUILDER_BACKUP_DIR="$tmp/backups"; trap 'rm -rf "$tmp"' EXIT
site="$tmp/site"
mkdir -p "$tmp/bin" "$site/wp-content/themes/custom" "$site/wp-content/plugins/own-a" "$site/wp-content/plugins/own-b" "$site/wp-content/plugins/vendor-x"
touch "$site/wp-load.php" "$site/wp-config.php"
plug() { printf '{"file":"%s/%s.php","slug":"%s","name":"%s","update_uri":"","active":true,"known_to_updater":%s,"path":"wp-content/plugins/%s"}' "$1" "$1" "$1" "$1" "$2" "$1"; }
printf '{"home":"https://x.test","blogname":"X","locale":"en_US","pll_default":null,"pll_languages":[],"multisite":false,"php":"8.2.1","wp":"6.8","stylesheet":"custom","template":"custom","theme_path":"wp-content/themes/custom","parent_path":null,"theme_known_to_updater":false,"parent_known_to_updater":null,"plugins":[%s,%s,%s],"mu_plugins":[],"mu_path":"wp-content/mu-plugins"}' \
  "$(plug own-a false)" "$(plug own-b false)" "$(plug vendor-x true)" >"$tmp/probe.json"
cat >"$tmp/bin/wp" <<SH
#!/usr/bin/env bash
printf '<<WPCB-PROBE>>'; cat "$tmp/probe.json"; printf '<<END-WPCB-PROBE>>\n'
SH
chmod +x "$tmp/bin/wp"; export PATH="$tmp/bin:$PATH"
jq_() { node -e "const j=JSON.parse(require('fs').readFileSync(0,'utf8'));const v=($1);console.log(typeof v==='string'?v:JSON.stringify(v))"; }

$cfg adopt "$site" >/dev/null || fail "adopt failed"
[ "$(jq_ 'j.code_scope.external===undefined' <"$site/.wp-create.json")" = true ] || fail "detection must not invent an external list"
if grep -F 'External code' "$site/.claude/CLAUDE.md" >/dev/null; then fail "the block gained a row for a manifest with no external code"; fi

# An old manifest (no external key) validates; both entry forms validate.
$cfg validate "$site" >/dev/null || fail "manifest without code_scope.external no longer validates"
$cfg code-scope "$site" external wp-content/plugins/own-a >/dev/null || fail "code-scope external (plain) failed"
$cfg code-scope "$site" external wp-content/plugins/own-b --repo=git@example.test:org/own-b.git --install='bin/install.sh <site>' >/dev/null || fail "code-scope external with repo failed"
[ "$(jq_ 'j.code_scope.external[0]' <"$site/.wp-create.json")" = wp-content/plugins/own-a ] || fail "plain entry not stored as a path"
[ "$(jq_ 'j.code_scope.external[1].repo' <"$site/.wp-create.json")" = git@example.test:org/own-b.git ] || fail "repo not stored"
[ "$(jq_ 'j.code_scope.editable.includes("wp-content/plugins/own-a")||j.code_scope.read_only.includes("wp-content/plugins/own-a")' <"$site/.wp-create.json")" = false ] || fail "a path stayed in two lists"
need_token "$site/.claude/CLAUDE.md" 'repo: git@example.test:org/own-b.git' "the generated block does not name the repo"
$cfg validate "$site" >/dev/null || fail "validate after code-scope"

# A path in two categories is an error; so is a bad entry or an unknown key.
cp "$site/.wp-create.json" "$tmp/good.json"
node -e "const f=process.argv[1],j=JSON.parse(require('fs').readFileSync(f));j.code_scope.editable.push('wp-content/plugins/own-a');require('fs').writeFileSync(f,JSON.stringify(j))" "$site/.wp-create.json"
if $cfg validate "$site" >/dev/null 2>"$tmp/err"; then fail "a path in editable and external validated"; fi
need_token "$tmp/err" 'in both' "the two-lists error is not named"
cp "$tmp/good.json" "$site/.wp-create.json"
node -e "const f=process.argv[1],j=JSON.parse(require('fs').readFileSync(f));j.code_scope.external.push({path:'wp-content/plugins/vendor-x',colour:'red'});require('fs').writeFileSync(f,JSON.stringify(j))" "$site/.wp-create.json"
if $cfg validate "$site" >/dev/null 2>&1; then fail "an unknown key in an external entry validated"; fi
cp "$tmp/good.json" "$site/.wp-create.json"

# code-scope refuses a missing path and a repo on another list; refresh and re-adoption keep external.
if $cfg code-scope "$site" external wp-content/plugins/nope >/dev/null 2>&1; then fail "a missing path was accepted"; fi
if $cfg code-scope "$site" editable wp-content/plugins/own-a --repo=x >/dev/null 2>&1; then fail "--repo accepted on editable"; fi
for repo in 'https://u:tok@example.test/org/own-b.git' 'u:tok@example.test/org/own-b.git' 'https://example.test/org/own-b.git?token=tok'; do
  if $cfg code-scope "$site" external wp-content/plugins/own-b --repo="$repo" >/dev/null 2>&1; then fail "a repo with credentials was accepted: $repo"; fi
done
[ "$(jq_ 'j.code_scope.external[1].repo' <"$site/.wp-create.json")" = git@example.test:org/own-b.git ] || fail "a refused repo replaced the stored one"
$cfg code-scope "$site" external wp-content/plugins/own-b --repo=ssh://git@example.test/org/own-b.git >/dev/null 2>&1 || fail "ssh://git@ was refused as a credential"
$cfg code-scope "$site" external wp-content/plugins/own-b --repo=git@example.test:org/own-b.git >/dev/null || fail "could not restore the scp repo"
$cfg refresh "$site" >/dev/null || fail "refresh failed"
[ "$(jq_ 'j.code_scope.external.length' <"$site/.wp-create.json")" = 2 ] || fail "refresh dropped the external list"
$cfg adopt "$site" --replace >/dev/null || fail "re-adopt failed"
[ "$(jq_ 'j.code_scope.external.length' <"$site/.wp-create.json")" = 2 ] || fail "re-adoption dropped the external list"
[ "$(jq_ 'j.code_scope.editable.includes("wp-content/plugins/own-a")' <"$site/.wp-create.json")" = false ] || fail "re-adoption put an external path back in editable"
rm -rf "$site/wp-content/plugins/own-a"
printf '{"home":"https://x.test","blogname":"X","locale":"en_US","pll_default":null,"pll_languages":[],"multisite":false,"php":"8.2.1","wp":"6.8","stylesheet":"custom","template":"custom","theme_path":"wp-content/themes/custom","parent_path":null,"theme_known_to_updater":false,"parent_known_to_updater":null,"plugins":[%s,%s],"mu_plugins":[],"mu_path":"wp-content/mu-plugins"}' "$(plug own-b false)" "$(plug vendor-x true)" >"$tmp/probe.json"
$cfg refresh "$site" >/dev/null || fail "refresh after a plugin was deleted failed"
[ "$(jq_ 'j.code_scope.external.length' <"$site/.wp-create.json")" = 1 ] || fail "a deleted plugin stayed in external"
$cfg code-scope "$site" external wp-content/plugins/own-b --unset >/dev/null || fail "--unset failed"
[ "$(jq_ 'j.code_scope.external.length' <"$site/.wp-create.json")" = 0 ] || fail "--unset did not drop the entry"

# The contracts every agent and the fix phase read.
for a in a11y geo performance practices security seo ux; do
  need_token "agents/wp-audit-$a.md" 'code_scope.external' "wp-audit-$a does not know the external scope"
  need_token "agents/wp-audit-$a.md" 'Owner: <repo>' "wp-audit-$a does not report external findings against the repo"
done
need_token skills/wp-audit-run/references/fix.md 'code_scope.external' 'the fix phase may write under an external path'
need_token skills/wp-audit-run/references/adopted-site.md 'code-scope' 'adopted-site.md does not say how an operator marks external code'
need_token commands/wp-adopt.md 'code_scope.external' 'wp-adopt.md does not document code_scope.external'
echo "ok: code_scope.external"
