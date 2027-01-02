#!/usr/bin/env bash
# Instructions in one file that another file forbids, or that name a command for work it does not
# do. An agent follows whichever it read last, so the build came out wrong and nothing failed.
set -euo pipefail
cd "$(dirname "$0")/../.."
. tests/lib/assert.sh
gone() { [ "$(grep -Fc -- "$2" "$1" || true)" = 0 ] || fail "$1 is back to: $2 ($3)"; }

# /wp-polish normalizes demo HTML. The full build ran it after seeding "to clean the site".
y=commands/wp-yolo.md
need_token $y '**Leftover sweep** — MANDATORY'
need_token $y '**Never run `/wp-polish` in this phase.**'
need_token $y 'scripts/audit-menu-links.php'
[ "$(sed -n '/^## Step 5: Phase 3/,/^## Step 5\.5/p' $y | grep -c '^[0-9]*\. \*\*`/wp-polish')" = 0 ] || fail "$y runs /wp-polish over the built site again"

# A teaser that only an inner page has was injected into the front page, and nowhere else.
need_token $y '**`--no-inject`**'
need_token $y 'without that line the page ships without the section'
need_token commands/wp-cpt.md '`--no-inject` = build the teaser'
need_token commands/wp-cpt.md '`page_template == page-<slug>.php` for each slug of `--pages`' "a teaser on an inner page has no fields there"
need_token $y '**`--pages <slug,slug>`**'
need_token $y '`Template Name:` header `/wp-page custom` wrote'
need_token commands/wp-seed.md 'invalid_page_template'
gone commands/wp-cpt.md 'Bilingual variants per `wp-bilingual`' "wp-acf forbids them under Polylang"

# The primary language has no suffix; posts under Polylang have none at all; options always do.
n=skills/wp-section-run/references/non-contact.md
gone $n '<section>_<element>_en' "a suffixed primary field is one prefix_get_field() never reads"
need_token $n '`i18n strategy: polylang`: NO language variants'
gone commands/wp-settings.md '<field_name>_en' "a suffixed primary field is one prefix_get_field() never reads"
for f in commands/wp-header.md commands/wp-footer.md commands/wp-settings.md; do
  need_token $f 'one set for the whole' "$f does not say that options keep their _<lang> fields"
done
gone commands/wp-header.md 'emit no `_<lang>` duplicate fields' "wp-acf keeps them in options"
need_token agents/wp-acf.md 'The ONE exception is the **theme settings / options group**'

# Without --out the converted demo went to a file nothing reads and /wp-seed publishes.
d=skills/wp-init-run/references/demo-first.md
need_token $d '/wp-tailwindify demo/index.html --out demo/index.html'
# ...but that backup is what /wp-yolo reads as "already converted", and it stopped every project.
need_token $d 'sha256sum demo/index.html > demo/.original/.by-init'
need_token skills/wp-yolo-run/references/normalize.md '  mv demo/.original/*.html demo/' "the printed way out of the guard does not open it"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; mkdir -p "$T/demo/.original"
restore=$(grep -F "bash -c 'if [ -f demo/.original/.by-init ]" skills/wp-yolo-run/references/normalize.md)
[ -n "$restore" ] || fail "normalize.md no longer restores a demo that only /wp-init converted"
echo plain > "$T/demo/.original/index.html"; echo tailwind > "$T/demo/index.html"
( cd "$T"; sha256sum demo/index.html > demo/.original/.by-init; echo edited >> demo/index.html; bash -c "$restore" )
[ "$(tail -n 1 "$T/demo/index.html")" = edited ] || fail "the restore throws away edits made after /wp-init"
( cd "$T"; sha256sum demo/index.html > demo/.original/.by-init; bash -c "$restore" >/dev/null )
[ "$(cat "$T/demo/index.html")" = plain ] && [ ! -e "$T/demo/.original/.by-init" ] || fail "a demo only /wp-init converted is not restored"
[ -z "$(find "$T/demo/.original" -name '*.html')" ] || fail "a run cut short after the restore leaves a backup that blocks the next one"
# The plain copy survives every order of events; a second demo brings its own.
aside=$(grep -F "bash -c 'o=demo/.original; rm -f" $d | sed 's/^ *//')
backup=$(grep -F "bash -c 'o=demo/.original; mkdir" $d | sed 's/^ *//')
[ -n "$aside" ] && [ -n "$backup" ] || fail "$d no longer backs the demo up"
init() { # init [new demo]: what /wp-init does to a demo it converts
  local said; [ $# -eq 0 ] || { echo "$1" > demo/index.html; bash -c "$aside"; }
  said=$(bash -c "$backup"); echo "$(cat demo/index.html)-tw" > demo/index.html
  [ "$said" = 'backup: not from this page' ] || sha256sum demo/index.html > demo/.original/.by-init
}
yolo() { bash -c "$restore" >/dev/null; cat demo/index.html; }
fresh() { rm -rf "${T:?}/demo"; mkdir "$T/demo"; cd "$T"; }
( fresh; init v1; init; [ "$(yolo)" = v1 ] ) || fail "/wp-init twice over one demo takes the converted page for the original"
( fresh; echo v1 > demo/index.html; bash -c "$backup" >/dev/null; init; [ "$(yolo)" = v1 ] ) || fail "/wp-init cut short after its backup blocks the full build for good"
( fresh; init v1; init v2; [ "$(yolo)" = v2 ] && [ "$(cat demo/.original/index.html.*)" = v1 ] ) || fail "a second demo builds the first one, or loses its original"
( fresh; mkdir demo/.original; echo plain > demo/.original/index.html; echo built-tw > demo/index.html; init
  [ "$(yolo)" = built-tw-tw ] && [ "$(cat demo/.original/index.html)" = plain ] ) || fail "/wp-init over a demo a full build converted loses the plain copy"

# A command that dispatches an agent must be allowed to.
for c in wp-init wp-woo-setup; do
  [ "$(sed -n '2,6p' "commands/$c.md" | grep -Ec '^allowed-tools:.*[ ,]Agent([ ,]|$)')" = 1 ] || fail "commands/$c.md dispatches agents without Agent in allowed-tools"
done
echo "PASS: commands and agents agree"
