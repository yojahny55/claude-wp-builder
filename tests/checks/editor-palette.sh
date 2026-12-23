#!/usr/bin/env bash
# The block editor never read the theme's `@theme` colours, so it offered WordPress's default
# swatches on every generated site. bin/editor-palette.mjs writes them to inc/editor-palette.php
# and the starter registers that file. Pinned: which tokens become swatches, that --check sees a
# stale file and writes nothing, that the shipped starter is in step with its own tokens, and that
# the theme ships no theme.json (it changes the markup core prints for group blocks).
set -euo pipefail
. "$(dirname "$0")/../lib/assert.sh"
require_tool node php
cd "$(dirname "$0")/../.." || exit 1
tool="${TOOL:-bin/editor-palette.mjs}"
starter="starter-theme/__tailwind__"
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT

run() { OUT=$(node "$tool" "$@" 2>&1) && RC=0 || RC=$?; }
swatches() { php -r 'define("ABSPATH", "/"); foreach (require $argv[1] as $c) echo $c["slug"], "|", $c["name"], "|", $c["color"], "\n";' "$1/inc/editor-palette.php"; }

mkdir -p "$W/t/assets/css/src/tailwindcss"
css="$W/t/assets/css/src/tailwindcss/main.css"
cat > "$css" <<'CSS'
@import "tailwindcss";
@source not "../../../../template-parts/*.php"; /* it's a glob, not a comment */
/* @theme { --color-commented: #000001; } */
@theme static {
  --color-*: initial;
  --color-ink: #101010;
  --color-ink-soft: oklch(0.55 0.02
    260);
  --color-accent: #aa0000;
  --color-accent: #bb0000; /* the later one wins */
  --color-dark: var(--color-ink);
  --color-ghost: transparent;
  --color-red-500: initial;
  --color-mixed: color-mix(in srgb, var(--color-ink) 50%, white);
  --font-primary: "It's {odd}", serif;
}
.x { --color-outside: #000002; }
@theme { --color-late: rgb(1 2 3 / 50%); }
CSS

run "$W/t" --check
[ "$RC" = 1 ] || fail "--check with no palette file: exit $RC: $OUT"
[ ! -e "$W/t/inc" ] || fail "--check wrote something"
run "$W/t"; [ "$RC" = 0 ] || fail "writing failed: exit $RC: $OUT"
grep -Fq -- '--color-mixed' <<<"$OUT" || fail "a token with no fixed colour was dropped in silence: $OUT"
if grep -Fq -- '--color-dark' <<<"$OUT"; then fail "an alias of a swatch is reported as a problem: $OUT"; fi
want='ink|Ink|#101010
ink-soft|Ink soft|oklch(0.55 0.02 260)
accent|Accent|#bb0000
late|Late|rgb(1 2 3 / 50%)'
got=$(swatches "$W/t")
[ "$got" = "$want" ] || fail "wrong swatches:
$got"
run "$W/t" --check; [ "$RC" = 0 ] || fail "--check right after writing: exit $RC: $OUT"
sed -i 's/#101010/#202020/' "$css"
before=$(cksum < "$W/t/inc/editor-palette.php")
run "$W/t" --check; [ "$RC" = 1 ] || fail "--check missed a changed token: exit $RC"
[ "$before" = "$(cksum < "$W/t/inc/editor-palette.php")" ] || fail "--check rewrote the file"

# Nothing to read, and usage.
echo '.a { color: red; }' > "$css"; run "$W/t"; [ "$RC" = 2 ] || fail "no @theme block: exit $RC"
run "$W/none"; [ "$RC" = 2 ] || fail "no main.css: exit $RC"
run; [ "$RC" = 64 ] || fail "no argument: exit $RC"
run "$W/t" --fix; [ "$RC" = 64 ] || fail "unknown option: exit $RC"

# The starter ships in step with its tokens and hands them to the editor.
run "$starter" --check; [ "$RC" = 0 ] || fail "the starter's palette is out of date: $OUT"
[ ! -e "$starter/theme.json" ] || fail "the starter ships a theme.json, which changes the front-end markup"
cat > "$W/probe.php" <<'PHP'
<?php
define( 'ABSPATH', '/' );
$hooks = array();
$seen  = null;
function add_action( $h, $cb ) { global $hooks; $hooks[ $h ][] = $cb; }
function add_filter() {}
function remove_action() {}
function register_nav_menus() {}
function __( $s ) { return $s; }
function get_template_directory() { global $argv; return $argv[1]; }
function add_theme_support( $f, $a = null ) { global $seen; if ( 'editor-color-palette' === $f ) { $seen = $a; } }
require $argv[1] . '/inc/theme-setup.php';
$hooks['after_setup_theme'][0]();
echo null === $seen ? 'none' : implode( ',', array_column( $seen, 'slug' ) );
PHP
[ "$(php "$W/probe.php" "$starter")" = "primary,secondary,accent,dark,light,gray" ] || fail "the starter does not register its palette: $(php "$W/probe.php" "$starter")"
cp -R "$starter" "$W/old"; rm "$W/old/inc/editor-palette.php"
[ "$(php "$W/probe.php" "$W/old")" = none ] || fail "a theme with no palette file does not fall back to none"

need_token commands/wp-init.md 'bin/editor-palette.mjs' "/wp-init no longer generates the editor palette"
need_token skills/wp-finalize-run/references/tailwind-convention.md 'bin/editor-palette.mjs" <theme-dir> --check' "/wp-finalize no longer checks the editor palette"
need_token skills/wp-tailwind-system/SKILL.md 'bin/editor-palette.mjs' "wp-tailwind-system no longer says to regenerate the palette"

echo PASS
