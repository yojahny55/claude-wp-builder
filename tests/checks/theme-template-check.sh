#!/usr/bin/env bash
# bin/theme-template-check.mjs is the gate for three defects that shipped silently:
#  - sixteen inc/seed/*.php files without the ABSPATH guard the agents already required;
#  - `group-aria-[expanded=&quot;false&quot;]:rotate-90` in a template: an HTML entity in
#    an arbitrary variant, so Tailwind emitted nothing and the icon never rotated;
#  - role="tab" markup whose script only moved the marker and never switched a panel.
# This runs the script against a fixture theme and mutations of it, and asserts what it
# decided, then asserts /wp-finalize and the practices audit actually run it.
set -euo pipefail
cd "$(dirname "$0")/../.."
. tests/checks/lib/expand-command.sh; expand_command commands/wp-finalize.md; wp_finalize=$EXPANDED
fail() { echo "FAIL: $*"; exit 1; }
command -v node >/dev/null || { echo "SKIP: node not installed"; exit 0; }

bin=bin/theme-template-check.mjs
fx=tests/fixtures/theme-template-check
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fresh() { rm -rf "$tmp/t"; cp -R "$fx" "$tmp/t"; }
expect_pass() { node "$bin" "$tmp/t" > "$tmp/out" 2>&1 || { cat "$tmp/out"; fail "expected PASS: $1"; }; }
expect_fail() {
  if node "$bin" "$tmp/t" > "$tmp/out" 2>&1; then cat "$tmp/out"; fail "expected FAIL: $1"; fi
  grep -Fq -- "$2" "$tmp/out" || { cat "$tmp/out"; fail "FAIL did not name: $2 ($1)"; }
}
# A sed that matches nothing exits 0 and would leave the case testing the clean fixture:
# every mutation is followed by a check that its text is really there.
applied() { grep -Fq -- "$2" "$1" || fail "mutation did not apply: $2 in $1"; }

fresh; expect_pass "the clean fixture"
grep -Fq 'runtime-built token(s) could not be verified' "$tmp/out" \
  || fail "a runtime-built class is not reported as unverifiable"

# (a) an HTML entity inside a class token fails, whatever the CSS holds.
fresh
sed -i 's/group-aria-\[expanded=false\]/group-aria-[expanded=\&quot;false\&quot;]/' "$tmp/t/index.php"
applied "$tmp/t/index.php" 'group-aria-[expanded=&quot;false&quot;]'
expect_fail "entity in an arbitrary variant" 'HTML entity inside class token'

# (b) a utility-shaped token the compiled CSS never emitted fails.
fresh; sed -i 's/class="flex mt-4/class="flex mt-[31px]/' "$tmp/t/index.php"
applied "$tmp/t/index.php" 'class="flex mt-[31px]'
expect_fail "arbitrary value missing from dist" '"mt-[31px]" looks like a Tailwind utility'
fresh; sed -i 's/class="flex mt-4/class="flex hover:mt-4/' "$tmp/t/index.php"
applied "$tmp/t/index.php" 'class="flex hover:mt-4'
expect_fail "variant missing from dist" '"hover:mt-4"'
fresh; sed -i 's/bg-brand/bg-brandx text-primary/' "$tmp/t/index.php"
applied "$tmp/t/index.php" 'bg-brandx text-primary'
echo '@theme { --color-primary: #000; }' >> "$tmp/t/assets/css/src/tailwindcss/main.css"
expect_fail "theme-colour utility missing from dist" '"text-primary"'
# A value that is no token (`brandx`) reads like a component class (`text-block`): by
# design it is not utility-shaped, so the typo is a known blind spot, not a finding.
if grep -Fq '"bg-brandx"' "$tmp/out"; then cat "$tmp/out"; fail "bg-brandx was read as a utility"; fi

# A regular expression that looks for class="..." is not markup, and tests/ is never rendered; a real
# utility in the same file still fails.
fresh; mkdir -p "$tmp/t/tests"
cat >"$tmp/t/inc/regex.php" <<'PHP'
<?php
defined( 'ABSPATH' ) || exit;
preg_match( '#<nav\b[^>]*class="[^"]*crumbs[^"]*"[^>]*>#', $html );
preg_match( '#class="(?:field__label|mt-[31px])"#', $html );
PHP
printf "<?php\ndefined( 'ABSPATH' ) || exit;\necho '<p class=\"mt-[77px]\">';\n" >"$tmp/t/tests/t.php"
expect_pass "regular expressions and tests/ are not markup"
printf "echo '<p class=\"mt-[78px]\">';\n" >>"$tmp/t/inc/regex.php"
expect_fail "a real utility beside a pattern" '"mt-[78px]"'
# `)*` and `)+` inside brackets are calc() arithmetic or a selector, not a quantifier.
for u in 'w-[calc(var(--gap)*2)]' '[--gap:calc(var(--a)*2)]' '[&:has(.a)+*]:m-1' '[&[data-open]+*]:m-1'; do
  fresh
  printf "<?php\ndefined( 'ABSPATH' ) || exit;\necho '<p class=\"%s mt-[79px]\">';\n" "$u" >"$tmp/t/inc/calc.php"
  expect_fail "a utility beside $u" '"mt-[79px]"'
done
fresh
printf "<?php\ndefined( 'ABSPATH' ) || exit;\npreg_match( '#class=\"[a-z-]*crumbs mt-[79px]#', \$h );\n" >"$tmp/t/inc/quant.php"
expect_pass "a quantified character class is a pattern"

# Noise stays out: BEM, js-* hooks, plain words, partly-dynamic tokens.
fresh
sed -i 's/card__title js-toggle text-block/card__title card--featured js-open-menu text-block menu-item/' "$tmp/t/index.php"
applied "$tmp/t/index.php" 'card--featured js-open-menu text-block menu-item'
# The fixture ends inside PHP, so close it before appending markup.
printf '?>\n<div class="card--<?php echo esc_attr( $mod ); ?>"></div>\n' >> "$tmp/t/index.php"
expect_pass "non-utility and dynamic tokens"
grep -Fq 'CANNOT VERIFY' "$tmp/out" || fail "a partly runtime-built token is not named as CANNOT VERIFY"
# Every runtime part is named: a NUL left in the output makes grep treat the report as binary.
fresh
printf '?>\n<div class="card--<?php echo $a; ?><?php echo $b; ?>"></div>\n' >> "$tmp/t/index.php"
expect_pass "a token with two runtime parts"
grep -aFq '"card--<php><php>" is built at runtime' "$tmp/out" || fail "a token with two runtime parts is not named whole"
[ "$(tr -d '\000' <"$tmp/out" | wc -c)" = "$(wc -c <"$tmp/out")" ] || fail "the report carries NUL bytes"

# abspath: a missing guard and the unquoted (PHP 8 fatal) form both fail.
fresh; printf '<?php\nreturn array();\n' > "$tmp/t/inc/seed/data.php"
expect_fail "seed without a guard" "inc/seed/data.php: no defined( 'ABSPATH' ) guard"
fresh; sed -i "s/defined( 'ABSPATH' ) || exit;/defined( ABSPATH ) || exit;/" "$tmp/t/inc/seed/items.php"
applied "$tmp/t/inc/seed/items.php" 'defined( ABSPATH ) || exit;'
expect_fail "unquoted ABSPATH" 'unquoted defined( ABSPATH )'
fresh; printf '<?php return array();\n' > "$tmp/t/assets/js/src/index.asset.php"
expect_pass "a generated *.asset.php is not a template"

# widgets: tab/accordion markup needs its module imported.
fresh; printf '?>\n<button role="tab">A</button>\n' >> "$tmp/t/index.php"
expect_fail "tabs without tabs.js" 'does not import ./tabs.js'
echo "import './tabs.js';" >> "$tmp/t/assets/js/src/index.js"
echo 'export {};' > "$tmp/t/assets/js/src/tabs.js"
expect_pass "tabs with tabs.js"
fresh; printf '?>\n<button data-accordion-trigger aria-expanded="true">Q</button>\n' >> "$tmp/t/index.php"
expect_fail "accordion without accordion.js" 'does not import ./accordion.js'
fresh; printf '?>\n<div data-directory><ul><li data-filter-item>A</li></ul></div>\n' >> "$tmp/t/index.php"
expect_fail "directory filter without directory-filter.js" 'does not import ./directory-filter.js'

# Comments are not code: a docblock naming the unquoted form, a commented-out class or
# tab, in PHP (`//`, `#`, `/* */`) or HTML (`<!-- -->`), fails nothing.
fresh; sed -i 's/ \* Fixture seed\./ * Fixture seed. Never write defined( ABSPATH ) unquoted./' "$tmp/t/inc/seed/items.php"
applied "$tmp/t/inc/seed/items.php" 'Never write defined( ABSPATH ) unquoted.'
expect_pass "unquoted ABSPATH inside a docblock"
fresh; cat "$fx/comments.php.txt" >> "$tmp/t/index.php"
expect_pass "classes and a tab inside PHP and HTML comments"
# ...while markup in a PHP string, even next to a URL or a trailing comment, is still read.
fresh; printf "\$u = 'https://example.test/#a'; echo '<div class=\"mt-[31px]\">'; // note\n" >> "$tmp/t/index.php"
expect_fail "class in a PHP string beside a URL and a comment" '"mt-[31px]"'
fresh; printf "?>\n<!-- note --><button role=\"tab\">A</button>\n" >> "$tmp/t/index.php"
expect_fail "tab markup after an HTML comment" 'does not import ./tabs.js'

# Only selectors define classes: `.mt-7` inside a declaration value does not.
fresh; sed -i 's/class="flex mt-4/class="flex mt-7/' "$tmp/t/index.php"
applied "$tmp/t/index.php" 'class="flex mt-7'
echo '.x{content:".mt-7";opacity:0.5}' >> "$tmp/t/assets/css/dist/main.css"
expect_fail "a class named only in a declaration" '"mt-7"'

# Families outside the spacing/colour prefixes are checked; their component look-alikes are not.
fresh; sed -i 's/class="flex mt-4/class="flex pointer-events-non select-none table-cell select-wrapper table-responsive/' "$tmp/t/index.php"
applied "$tmp/t/index.php" 'pointer-events-non select-none table-cell select-wrapper table-responsive'
expect_fail "pointer-events typo" '"pointer-events-non"'
grep -Fq '"select-none"' "$tmp/out" || { cat "$tmp/out"; fail "select-none missing from dist is not reported"; }
grep -Fq '"table-cell"' "$tmp/out" || { cat "$tmp/out"; fail "table-cell missing from dist is not reported"; }
if grep -Eq '"(select-wrapper|table-responsive)"' "$tmp/out"; then cat "$tmp/out"; fail "a component class was read as a utility"; fi

# No compiled CSS: the class rule skips instead of failing a theme that is not built.
fresh; rm -rf "$tmp/t/assets/css/dist"; expect_pass "no dist"
grep -Fq 'SKIP classes' "$tmp/out" || fail "a theme without dist/ does not report the class rule as skipped"

# Bad arguments are a usage error (exit 2) that says what is wrong, never a silent run.
# usage_err <expected message> <args...>
usage_err() {
  local why=$1 rc=0
  shift
  node "$bin" "$@" > "$tmp/out" 2>&1 || rc=$?
  [ "$rc" = 2 ] || { cat "$tmp/out"; fail "exit $rc, not 2, for: $*"; }
  grep -Fq -- "$why" "$tmp/out" || { cat "$tmp/out"; fail "usage error did not say: $why"; }
}
usage_err '--rule needs a value' "$fx" --rule
usage_err 'unknown rule: bogus' "$fx" --rule bogus
usage_err 'unknown option: --rules' --rules abspath "$fx"
usage_err 'missing theme dir' --rule abspath
usage_err 'not a directory' "$tmp/nope"
usage_err 'more than one theme dir' "$fx" "$fx"
node "$bin" --rule abspath "$fx" > "$tmp/out" 2>&1 || { cat "$tmp/out"; fail "--rule before the theme dir is not accepted"; }

# ── PHP traps that are silent, or fatal only with certain data ───────────────
# add <file> <php or markup>: append to a fixture file (the fixtures end inside PHP).
add() { printf '%s\n' "$2" >> "$tmp/t/$1"; }

# arbitrary: PHP inside the brackets of a class token is never compiled.
fresh; add index.php '?>
<div class="[--w:<?php echo (int) $w; ?>%] w-[<?php echo (int) $x; ?>px]"></div>'
expect_fail "PHP inside arbitrary brackets" 'PHP inside the brackets of class token'
grep -Fq 'style="--x:' "$tmp/out" || fail "arbitrary message does not point at style=\"--x:…\""
fresh; add index.php "echo '<div class=\"w-[' . \$w . 'px]\">';"
expect_fail "PHP string breaking out inside brackets" 'PHP inside the brackets'
fresh; add index.php '?>
<div class="card--<?php echo esc_attr( $m ); ?> w-[<?php echo 1; ?>px]x"></div>'
node "$bin" "$tmp/t" --rule classes > "$tmp/out" 2>&1 || fail "--rule classes alone must not fail on a bracketed runtime token"
fresh; add index.php '?>
<div class="card--<?php echo esc_attr( $m ); ?> mt-4"></div>'
expect_pass "PHP outside the brackets is CANNOT VERIFY, not a failure"
grep -Fq 'CANNOT VERIFY' "$tmp/out" || fail "token with PHP outside brackets is no longer CANNOT VERIFY"

# globals: a main template assigning a global that the_post() overwrites.
fresh; add index.php '$pages = $wp_query->max_num_pages;'
expect_fail "top-level \$pages in a main template" 'top-level assignment to the WordPress global $pages'
fresh; printf '<?php\ndefined( '"'"'ABSPATH'"'"' ) || exit;\n$id = get_the_ID();\n' > "$tmp/t/single-thing.php"
expect_fail "top-level \$id in single-*.php" 'single-thing.php:3'
fresh; mkdir "$tmp/t/page-templates"; printf '<?php\ndefined( '"'"'ABSPATH'"'"' ) || exit;\nif ( true ) {\n\t$numpages += 1;\n}\n' > "$tmp/t/page-templates/wide.php"
expect_fail "assignment in a block of a page template" 'page-templates/wide.php:4'
fresh; add index.php 'function prefix_pages() { $pages = 1; return $pages; }
$cb = function () { $page = 2; $post = null; };
class Prefix_X { public function m() { $pages = 1; } }
foreach ( $items as $post ) { setup_postdata( $post ); }
global $post;
$more = 0;
$pages_total = 3;
$note = "$pages = 1 in a string";
$x = $post->ID === $page;'
expect_pass "locals, foreach/global idioms, \$more, strings, comparisons"
fresh; add index.php 'function prefix_pages() { return 1; }
$pages = 2;'
expect_fail "top level resumes after a function body" 'top-level assignment to the WordPress global $pages'
fresh; printf '<?php\ndefined( '"'"'ABSPATH'"'"' ) || exit;\n$pages = 1;\n' > "$tmp/t/inc/helper.php"
expect_pass "a file that is not a main template runs in a function scope"
fresh; printf '<?php\ndefined( '"'"'ABSPATH'"'"' ) || exit;\n$pages = 1;\n' > "$tmp/t/template-parts-card.php"
expect_pass "a root file whose name is no template-hierarchy name"

# sprintf: the format comes from an editable field.
fresh; add index.php "printf( get_field( 'count_label' ), \$n );"
expect_fail "printf with a field as format" 'format string of printf()'
fresh; add index.php "echo sprintf( (string) prefix_get_field( 'label', \$id ), \$n );"
expect_fail "sprintf with a cast prefixed helper" 'format string of sprintf()'
fresh; add index.php "echo vsprintf( trim( get_option( 'prefix_fmt' ) ),
	array( \$n ) );"
expect_fail "vsprintf over two lines" 'vsprintf'
fresh; add index.php "echo sprintf( __( '%d items', 'x' ), \$n ) . sprintf( '%s', get_field( 'a' ) );
echo str_replace( '{n}', \$n, (string) get_field( 'label' ) );
\$obj->printf( get_field( 'a' ) );"
expect_pass "translated format, field as an argument, str_replace, a method"

# wpdate: strtotime of a zoneless value, printed by wp_date.
fresh; add index.php "echo wp_date( 'j F', strtotime( \$date ) );"
expect_fail "wp_date of a zoneless strtotime" 'wp_date() of strtotime'
fresh; add index.php "echo wp_date(
	'j F',
	(int) strtotime( get_field( 'when' ) )
);"
expect_fail "multi-line wp_date over a field" 'wp_date() of strtotime'
fresh; add index.php "echo wp_date( 'j F', strtotime( \$date . ' 12:00:00 UTC' ) );
echo wp_date( 'j', strtotime( \$d . 'T00:00:00+00:00' ) );
echo wp_date( 'j', strtotime( 'now' ) );
echo date_i18n( 'j F', strtotime( \$date ) );
echo wp_date( 'j', \$ts );"
expect_pass "zone literal, constant, date_i18n, a timestamp"

# Review follow-ups.
# header/footer/sidebar/comments load through load_template(): $pages etc. are local there.
fresh; printf '<?php\ndefined( '"'"'ABSPATH'"'"' ) || exit;\n$pages = 1;\n$numpages = 2;\n$page = 3;\n$authordata = null;\n' > "$tmp/t/footer.php"
expect_pass "\$pages in footer.php is local to load_template()"
fresh; printf '<?php\ndefined( '"'"'ABSPATH'"'"' ) || exit;\n$post = null;\n$wp_query = null;\n' > "$tmp/t/header.php"
expect_fail "load_template() does declare \$post and \$wp_query global" 'header.php:3'
# An arrow function ends with its own expression: the block that follows is top level again.
fresh; add index.php 'if ( array_filter( $items, fn( $x ) => $x ) ) { $pages = 1; }'
expect_fail "a block after an arrow function in its condition" 'top-level assignment to the WordPress global $pages'
fresh; add index.php 'foreach ( array_map( fn( $a, $b ) => $a, $items ) as $i ) { $id = 5; }'
expect_fail "a loop over an array_map with an arrow function" 'global $id'
fresh; add index.php '$f = fn( $x, $y = array( 1, 2 ) ) => $page = $x;
$g = array_map( fn( $x ) => match ( $x ) { 1 => $pages = 1, default => $pages = 2 }, $items );'
expect_pass "an assignment inside an arrow function's own expression"
# `=>function` and `=>fn` with no space still open a scope; only `->` is a property.
fresh; add index.php '$a = array( "k"=>function() { $pages = 1; }, "j"=>fn( $x )=>$page = $x );'
expect_pass "closures right after => are function scopes"
# A variable or property named class/function opens no scope.
fresh; add index.php 'foreach ( $items as $class ) { $pages = 1; }'
expect_fail "a \$class variable opens no function scope" 'top-level assignment to the WordPress global $pages'
fresh; add index.php 'if ( $o->class ) { $id = 1; }
$k = Foo::class;'
expect_fail "->class opens no function scope" 'global $id'
# fn() is local; destructuring and an index are told apart.
fresh; add index.php '$f = fn( $x ) => $pages = $x;
$a = $items[ $pages ];
$b = array( $pages => 1 );'
expect_pass "arrow function, index use and array key are no assignment"
fresh; add index.php '[ $pages, $x ] = prefix_f();'
expect_fail "short-list destructuring" 'global $pages'
fresh; add index.php 'list( $x, $page ) = prefix_f();'
expect_fail "list() destructuring" 'global $page'
# wpdate: an IANA zone, a *_gmt source, a zone variable after the time literal.
fresh; add index.php "echo wp_date( 'j', strtotime( \$d . ' 12:00 America/Havana' ) );
echo wp_date( 'j', strtotime( \$row->post_date_gmt ) );
echo wp_date( 'j', strtotime( get_field( 'when_gmt' ) ) );
echo wp_date( 'j', strtotime( \$d . ' 12:00 ' . \$tz ) );"
expect_pass "zone shapes the first version flagged"
# arbitrary: the escaped double-quote form.
fresh; add index.php 'echo "<div class=\"p-[" . $x . "px]\">";'
expect_fail "escaped double-quote class string breaking inside brackets" 'PHP inside the brackets'
fresh; add index.php 'echo "<div class=\"flex mt-4\">" . $x;'
expect_pass "escaped double-quote class without PHP"
# sprintf: names in strings, acf_get_field, and =>sprintf are told apart.
fresh; add index.php "\$doc = 'printf( get_field( \"a\" ) )';
\$h = <<<TXT
sprintf( get_field( 'a' ), 1 )
TXT;
\$d = acf_get_field( 'field_1' ) ? sprintf( acf_get_field( 'x' ), 1 ) : 0;"
expect_pass "sprintf inside a string or heredoc, acf_get_field"
fresh; add index.php "\$m = array( 'a' =>sprintf( get_field( 'a' ), 1 ) );"
expect_fail "=>sprintf( is a call" 'format string of sprintf()'

# Both starters must pass their own gate.
for st in starter-theme/__tailwind__ starter-theme/__cinematic__; do
  node "$bin" "$st" > "$tmp/out" 2>&1 || { cat "$tmp/out"; fail "$st fails theme-template-check"; }
done

# Wired where a delivery and an audit actually run it.
# The invocation, not a prose mention of the path.
run_gate='node "?\$\{CLAUDE_PLUGIN_ROOT\}/bin/theme-template-check\.mjs"? '
grep -Eq "$run_gate" "$wp_finalize" || fail "/wp-finalize does not run theme-template-check"
grep -Eq "$run_gate" agents/wp-audit-practices.md || fail "wp-audit-practices does not run theme-template-check"

echo PASS
