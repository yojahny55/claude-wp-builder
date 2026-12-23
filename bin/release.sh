#!/usr/bin/env bash
# Prepare the files of a release: the four version references and the CHANGELOG block.
#
# Usage: bin/release.sh <X.Y.Z> [YYYY-MM-DD]
#
# Run it on a clean release/X.Y.Z branch. It bumps plugin.json, marketplace.json (twice) and
# the README badge, compiles changes/ with bin/changelog-release.sh, runs doc-sync-check and
# prints what is left. By hand, one of the four references or the order of the steps was easy
# to miss, and the gate only said so afterwards.
#
# It never commits, pushes, tags or publishes, and it never writes BACKLOG.md: the
# "Reconciled" line says that somebody checked the backlog against the release. A script that
# wrote the line would pass the gate without the check.
#
# Exit codes: 0 files ready (BACKLOG.md may still be pending, it says so), 1 refused (nothing
# written) or a gate failed after the bump, 64 usage.
set -euo pipefail
cd "$(dirname "$0")/.."

usage() { echo "usage: release.sh <X.Y.Z> [YYYY-MM-DD]" >&2; exit 64; }
refuse() { echo "release: $* (nothing was changed)" >&2; exit 1; }

[ $# -ge 1 ] && [ $# -le 2 ] || usage
ver=$1
date=${2:-$(date +%F)}
num='(0|[1-9][0-9]*)'
[[ "$ver" =~ ^$num\.$num\.$num$ ]] || usage
[[ "$date" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || usage

# BACKLOG.md's gate reads "Month D, YYYY", not an ISO date. BSD date has no -d.
human=$(LC_ALL=C date -d "$date" '+%B %-d, %Y' 2>/dev/null \
  || LC_ALL=C date -j -f %Y-%m-%d "$date" '+%B %e, %Y' 2>/dev/null | tr -s ' ') || human=
[ -n "$human" ] || refuse "$date is not a date"

plugin=.claude-plugin/plugin.json
market=.claude-plugin/marketplace.json

# Everything is checked before the first write, so a refusal leaves the tree as it was.
branch=$(git symbolic-ref --quiet --short HEAD || echo 'a detached HEAD')
[ "$branch" = "release/$ver" ] || refuse "on $branch, not on release/$ver"
[ -z "$(git status --porcelain)" ] || refuse "the working tree is not clean"
if git rev-parse --quiet --verify "refs/tags/v$ver" >/dev/null; then refuse "the tag v$ver already exists"; fi

cur=$(sed -nE 's/^ *"version": "([0-9]+\.[0-9]+\.[0-9]+)".*/\1/p' "$plugin" | sed -n 1p)
[ -n "$cur" ] || refuse "$plugin states no version"
newer() {  # newer A B: A is a later version than B
  local a1 a2 a3 b1 b2 b3
  IFS=. read -r a1 a2 a3 <<< "$1"
  IFS=. read -r b1 b2 b3 <<< "$2"
  [ "$a1" -ne "$b1" ] && { [ "$a1" -gt "$b1" ]; return; }
  [ "$a2" -ne "$b2" ] && { [ "$a2" -gt "$b2" ]; return; }
  [ "$a3" -gt "$b3" ]
}
newer "$ver" "$cur" || refuse "$ver is not later than the current $cur"

# count FILE TEXT: how many lines of FILE hold TEXT.
count() { grep -cF -- "$2" "$1" || true; }
json="\"version\": \"$cur\""
badge="version-$cur-blue"
[ "$(count "$plugin" "$json")" -eq 1 ] || refuse "$plugin should state $cur once"
[ "$(count "$market" "$json")" -eq 2 ] || refuse "$market should state $cur twice"
[ "$(count README.md "$badge")" -eq 1 ] || refuse "README.md should have one badge at $cur"

frags=$(find changes -maxdepth 1 -name '*.md' ! -name README.md | wc -l)
[ "$frags" -gt 0 ] || refuse "changes/ holds no fragment, so there is nothing to release"

# First, because it validates the fragments and writes nothing when one is wrong.
bash bin/changelog-release.sh "$ver" "$date" || refuse "the changelog could not be compiled"

tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
swap() {  # swap FILE OLD NEW, literally; `cat >` keeps the file's mode
  OLD=$2 NEW=$3 awk '{
    out = ""; rest = $0
    while ((i = index(rest, ENVIRON["OLD"])) > 0) {
      out = out substr(rest, 1, i - 1) ENVIRON["NEW"]
      rest = substr(rest, i + length(ENVIRON["OLD"]))
    }
    print out rest
  }' "$1" > "$tmp"
  cat "$tmp" > "$1"
}
swap "$plugin" "$json" "\"version\": \"$ver\""
swap "$market" "$json" "\"version\": \"$ver\""
swap README.md "$badge" "version-$ver-blue"
echo "release: $cur to $ver in $plugin, $market (twice) and the README badge"

if ! bash bin/doc-sync-check.sh; then
  echo "release: doc-sync-check failed after the bump. Fix it, or undo with: git restore --staged --worktree ." >&2
  exit 1
fi

# The freshness gate compares dates, so a second release on one day passes it with the
# reconciliation of the first. The version named in the paragraph tells the two apart.
recon=$(awk '/^\*\*Reconciled\*\* on /{on = 1} on && !NF {exit} on' BACKLOG.md)
echo
echo "Left to do, in this order:"
if bash tests/checks/backlog-freshness.sh >/dev/null 2>&1 && [ "$(grep -cF "v$ver" <<< "$recon" || true)" -gt 0 ]; then
  echo "  1. BACKLOG.md: already reconciled against v$ver."
else
  echo "  1. BACKLOG.md: PENDING. Check it against this release, then start its paragraph with"
  echo "     '**Reconciled** on $human against \`main\` at v$ver.' This script does not write it."
fi
cat <<EOF
  2. Read the merged PRs since v$cur and add to CHANGELOG.md any that landed with no fragment.
  3. Run every check: bash tests/run.sh -j 6 && bash bin/doc-sync-check.sh
  4. git commit -am "chore(release): v$ver", push release/$ver and open the PR.
  5. Once merged, on the merge commit:
       git tag -a v$ver <merge-sha> -m "v$ver" && git push origin v$ver
       awk '/^## \[/{on = index(\$0, "## [$ver]") == 1; next} on' CHANGELOG.md > <notes-file>
       env -u GH_TOKEN gh release create v$ver --verify-tag --title v$ver --notes-file <notes-file> --latest
EOF
