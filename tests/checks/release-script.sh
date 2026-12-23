#!/usr/bin/env bash
# A release moved four version references by hand, compiled the changelog and ran two gates,
# and a missed step only showed when a gate went red afterwards. bin/release.sh does that part.
# This runs it on a scratch clone of the repository: what it refuses (and that a refusal writes
# nothing), what it changes, and what it must leave to a person: BACKLOG.md, whose
# "Reconciled" line is worth nothing when a script writes it, and every commit, push and tag.
set -euo pipefail
cd "$(dirname "$0")/../.."
. tests/lib/assert.sh
require_tool git

tool=bin/release.sh
[ -x "$tool" ] || fail "$tool is missing or not executable"
need_token docs/releasing.md 'bash bin/release.sh X.Y.Z' "docs/releasing.md does not run bin/release.sh"
need_token commands/wp-contribute.md 'bash bin/release.sh X.Y.Z' "/wp-contribute release does not run bin/release.sh"

t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
r="$t/repo"; mkdir "$r"
# The files as they are now, uncommitted edits included.
git ls-files -z --cached --others --exclude-standard | while IFS= read -r -d '' f; do
  if [ -f "$f" ]; then printf '%s\0' "$f"; fi
done | tar -c --null -T - -f - | tar -xf - -C "$r"
[ -f "$r/$tool" ] && [ -f "$r/BACKLOG.md" ] || fail "the scratch copy is incomplete"
cd "$r"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.test GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.test

# Known versions and one known fragment, whatever this checkout holds.
cur=$(sed -nE 's/^ *"version": "([0-9.]+)".*/\1/p' .claude-plugin/plugin.json)
for f in .claude-plugin/plugin.json .claude-plugin/marketplace.json README.md; do
  sed "s/\"version\": \"$cur\"/\"version\": \"9.9.0\"/; s/version-$cur-blue/version-9.9.0-blue/" "$f" > "$t/f"; cat "$t/f" > "$f"
done
find changes -name '*.md' ! -name README.md -delete
printf '%s\n' '- **A fixture entry.** Text.' > changes/fixture.fixed.md
git init -q -b main . && git add -A && git commit -qm base
git checkout -qb release/9.10.0

# refuses WHY ARGS...: exits 1, says WHY, and leaves the tree as it found it.
refuses() {
  local why=$1 before rc=0; shift
  before=$(git status --porcelain; git stash list; git rev-parse HEAD)
  bash "$tool" "$@" > "$t/out" 2>&1 || rc=$?
  [ "$rc" = 1 ] || { cat "$t/out"; fail "release.sh $* exited $rc, not 1 ($why)"; }
  need_token "$t/out" "$why"
  [ "$(git status --porcelain; git stash list; git rev-parse HEAD)" = "$before" ] || fail "a refusal changed the tree ($why)"
}
for bad in '' 9.10 v9.10.0 9.010.0; do
  rc=0; bash "$tool" $bad >/dev/null 2>&1 || rc=$?
  [ "$rc" = 64 ] || fail "release.sh '$bad' exited $rc, not 64"
done
refuses 'not on release/9.11.0' 9.11.0
refuses '2026-02-30 is not a date' 9.10.0 2026-02-30
git checkout -qb release/9.8.9;  refuses 'is not later than the current 9.9.0' 9.8.9
git checkout -qb release/9.9.0;  refuses 'is not later than the current 9.9.0' 9.9.0
git checkout -q release/9.10.0
echo x > stray.txt;              refuses 'the working tree is not clean' 9.10.0; rm stray.txt
git tag v9.10.0;                 refuses 'the tag v9.10.0 already exists' 9.10.0; git tag -d v9.10.0 >/dev/null
# variant NAME WHY: commits the edit already made, expects the refusal, drops the commit.
variant() { git add -A; git commit -qm variant; refuses "$1" 9.10.0; git reset -q --hard HEAD~1; }
rm changes/fixture.fixed.md;                      variant 'holds no fragment'
printf 'no dash\n' > changes/fixture.fixed.md;    variant 'the changelog could not be compiled'
sed 's/version-9.9.0-blue/version-9.8.0-blue/' README.md > "$t/f"; cat "$t/f" > README.md
variant 'README.md should have one badge at 9.9.0'

# The release itself. 9.10.0 after 9.9.0: a comparison of strings would refuse it.
head=$(git rev-parse HEAD); backlog=$(git hash-object BACKLOG.md); today=$(date +%F)
bash "$tool" 9.10.0 > "$t/out" 2>&1 || { cat "$t/out"; fail "release.sh failed on a clean release branch"; }
[ "$(grep -c '"version": "9.10.0"' .claude-plugin/plugin.json)" = 1 ] || fail "plugin.json was not bumped"
[ "$(grep -c '"version": "9.10.0"' .claude-plugin/marketplace.json)" = 2 ] || fail "marketplace.json was not bumped twice"
[ "$(grep -c 'version-9.10.0-blue' README.md)" = 1 ] || fail "the README badge was not bumped"
grep -qx "## \[9.10.0\] - $today" CHANGELOG.md || fail "CHANGELOG.md has no dated 9.10.0 block"
[ ! -e changes/fixture.fixed.md ] || fail "the fragment was not consumed"
others=$(git status --porcelain | cut -c4- | grep -vxE '\.claude-plugin/(plugin|marketplace)\.json|README\.md|CHANGELOG\.md|changes/fixture\.fixed\.md' || true)
[ -z "$others" ] || fail "release.sh changed something else: $others"
[ "$(git diff HEAD --numstat -- .claude-plugin README.md | awk '{ n += $1 } END { print n }')" = 4 ] || fail "more than the four version lines changed"
[ "$(git hash-object BACKLOG.md)" = "$backlog" ] || fail "release.sh wrote BACKLOG.md: the reconciliation is a person's"
need_token "$t/out" 'BACKLOG.md: PENDING' "release.sh does not say that BACKLOG.md is pending"
human=$(LC_ALL=C date '+%B %-d, %Y')
need_token "$t/out" "'**Reconciled** on $human against" "release.sh does not give the date as backlog-freshness.sh reads it"
[ "$(git rev-parse HEAD)" = "$head" ] || fail "release.sh committed"
[ -z "$(git tag)" ] || fail "release.sh tagged"

# Two releases on one day: the first one's reconciliation has today's date and passes the
# freshness gate, and it is still not a reconciliation against this release.
recon() { awk -v l="**Reconciled** on $human against \`main\` at v$1. Checked." '/^\*\*Reconciled\*\* on /{print l; skip=1; next} skip && NF {next} {skip=0; print}' BACKLOG.md > "$t/f"; cat "$t/f" > BACKLOG.md; }
again() { git reset -q --hard "$head"; recon "$1"; git commit -qam recon; bash "$tool" 9.10.0 > "$t/out" 2>&1 || { cat "$t/out"; fail "release.sh failed after a reconciliation"; }; }
again 9.9.0;  need_token "$t/out" 'BACKLOG.md: PENDING' "a reconciliation against the release before counts for this one"
again 9.10.0; need_token "$t/out" 'already reconciled against v9.10.0' "a reconciliation against this release is not recognised"

echo PASS
