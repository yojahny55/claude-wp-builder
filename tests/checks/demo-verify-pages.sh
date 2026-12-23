#!/usr/bin/env bash
# demo-verify --pages <glob> walks some pages of a directory. A glob that matches nothing, or a
# target that is not a directory, is refused before a browser starts; the output says how many
# pages were left out; and no command that gates a build passes the flag.
set -euo pipefail
. "$(dirname "$0")/../lib/assert.sh"
cd "$(dirname "$0")/../.." || exit 1

tool=bin/demo-verify.mjs
need_token skills/wp-demo-verify-run/references/walk.md 'never a pass for the directory' "walk.md lets a partial walk read as a pass"
need_token commands/wp-demo-verify.md 'A partial round never creates `demo/VERIFY.md`' "a partial walk can mark the demo as verified"
need_token commands/wp-demo-verify.md "score only the pages listed in this run's" "old sheets can be scored after a partial walk"
need_token docs/commands.md '--pages <glob>' "docs/commands.md does not document --pages"
for f in commands/wp-demo.md commands/wp-yolo.md commands/wp-finalize.md skills/wp-demo-run skills/wp-yolo-run skills/wp-finalize-run skills/wp-demo-craft; do
  if [ "$(grep -rhE -- 'demo-verify.*--pages|--pages.*demo-verify' "$f" | wc -l)" -gt 0 ]; then fail "$f passes --pages: a gate walks the whole directory"; fi
done

require_tool node
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
mkdir "$work/demo"
for p in index about service-a; do
  printf '<!doctype html><html lang="en"><meta name="viewport" content="width=device-width"><title>%s</title><body><section><h1>%s</h1></section></body></html>' "$p" "$p" >"$work/demo/$p.html"
done
# A PLAYWRIGHT_CORE that does not exist ends in 2, so 1 is a refusal made before looking for one.
refused() { # refused <words> <args...>
  local words=$1 rc=0; shift
  out=$(PLAYWRIGHT_CORE="$work/none" node "$tool" "$@" 2>&1) || rc=$?
  [ "$rc" = 1 ] || fail "'$*' exits $rc, want 1: $out"
  case "$out" in *"$words"*) ;; *) fail "'$*' did not say: $words -- $out" ;; esac
}
refused 'matches none of: about.html, index.html' "$work/demo" --pages 'contact'
refused '"contact" matches none' "$work/demo" --pages 'about,contact'
refused 'matches none' "$work/demo" --pages 'service.a'
refused 'matches none' "$work/demo" --pages 'about,'
refused 'the target is' "$work/demo/index.html" --pages 'index'
refused 'the target is' https://example.invalid/ --pages 'index'
refused '--pages needs a value' "$work/demo" --pages

if ! node "$tool" --probe >/dev/null 2>&1; then
  [ "${CHECKS_REQUIRE_BROWSER:-0}" = 1 ] && fail "CHECKS_REQUIRE_BROWSER=1 and demo-verify --probe finds no browser"
  echo "PASS (static only -- no playwright-core or browser, the walk was NOT exercised)"
  exit 0
fi
walk() { # walk <want-pages> <out-dir> <args...>
  local want=$1 dir=$2 rc=0; shift 2
  out=$(node "$tool" "$work/demo" --out "$dir" --positions 2 --widths 800x600 --no-firefox --no-gaps --no-motion "$@" 2>&1) || rc=$?
  [ "$rc" = 0 ] || fail "'$*' exits $rc: $out"
  got=$(node -p 'JSON.parse(fs.readFileSync(process.argv[1])).pages.map((p) => p.url.split("/").pop()).join(" ")' "$dir/findings.json")
  [ "$got" = "$want" ] || fail "'$*' walked '$got', want '$want'"
}
( walk 'about.html' "$work/one" --pages about
  [ -d "$work/one/about" ] || fail "one page of a directory lost its own folder" ) &
one=$!
walk 'about.html service-a.html' "$work/two" --pages 'service-?, about.html'
case "$out" in *'walked 2 of the 3 pages'*) ;; *) fail "the output does not say the walk was partial: $out" ;; esac
wait "$one" || exit 1

echo "PASS: demo-verify --pages walks the matching pages and never calls that a pass for the rest"
