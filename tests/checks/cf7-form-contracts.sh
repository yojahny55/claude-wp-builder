#!/usr/bin/env bash
# wp-cf7 gaps found on a real build with custom listboxes:
#  a. a demo listbox (button + role=listbox) reaches CF7 as a [hidden] tag, which cannot be
#     required, so the form was sent with an empty country/area the demo requires. CF7 runs
#     `wpcf7_validate_{$type}` for every tag (includes/submission.php), so the fix is
#     wpcf7_validate_hidden, the hook CF7 runs for each tag (a hidden tag has no
#     .wpcf7-form-control-wrap, so CF7 shows no per-field message for it);
#  b. text, email, tel and textarea tags shipped with no maxlength;
#  c. the consent line was plain text instead of a link to the privacy policy of its language;
#  d. the cf7/*.html files and the seeded form drifted on both.
# The shipped examples must follow the rules they state, and the filter in the reference is
# executed, not only grepped.
set -euo pipefail
cd "$(dirname "$0")/../.."
. tests/lib/assert.sh
a=agents/wp-cf7.md
r=skills/wp-theme-standards/references/cf7-form-contracts.md

[ -f "$r" ] || fail "$r missing"
grep -Fq 'references/cf7-form-contracts.md' "$a" || fail "$a does not send the agent to the reference"
grep -Fq 'cf7-form-contracts.md' skills/wp-theme-standards/SKILL.md || fail "wp-theme-standards does not list the reference"
grep -Fq 'wpcf7_validate_hidden' "$a" || fail "$a does not name the wpcf7_validate_hidden filter"
grep -Fq "wpcf7_get_message( 'invalid_required' )" "$r" || fail "$r does not return the form's invalid_required message"
grep -Fq 'no `.wpcf7-form-control-wrap`' "$a" || fail "$a does not say why the visible control must show the error"
grep -Eiq 'fail(s)? (it )?on every submit' "$a" "$r" "changes/cf7-hidden-required-maxlength.fixed.md" && fail "a false claim is back: CF7 does not validate on submit in the browser"
grep -Fq 'strict `in_array`' "$a" || fail "$a does not say the allowed values are matched strictly"
grep -Fq 'MISMATCH' "$r" || fail "proof 3 does not compare the exact privacy URL per language"
grep -Fq 'No `[text]`, `[email]`, `[tel]`, `[url]` or `[textarea]` tag without `maxlength:N`' "$a" || fail "$a lacks the maxlength rule"
grep -Fq 'links to the privacy policy page of that form' "$a" || fail "$a lacks the consent link rule"
grep -Fq "grep -v 'maxlength:'" "$a" || fail "the final validation does not prove maxlength with a grep"
grep -Fq 'esc_url( prefix_cf7_privacy_url( <lang> ) )' "$a" || fail "the final validation does not prove the consent URL per language"
grep -Fq 'wpcf7_validate_hidden' <(sed -n '/^## Final validation/,$p' "$a") || fail "the final validation does not prove the hidden filter"

grep -Fq '__not_an_option__' "$r" || fail "proof 1 does not post a value outside the allowed list"
grep -Fq 'never its visible labels' "$a" || fail "$a does not say the allowed values come from what the listbox script writes"

# The shipped examples follow the rules (both directions: the proof grep must find none).
bad=$(grep -ohE '\[(text|email|tel|url|textarea)\*? [^]]*\]' "$a" "$r" | grep -v 'maxlength:' || true)
[ -z "$bad" ] || fail "an example tag in $a or $r has no maxlength: $bad"
plain=$(grep -ohE '\[acceptance[^]]*\][^[]*\[/acceptance\]' "$a" "$r" | grep -v '<a href=' || true)
[ -z "$plain" ] || fail "an example consent line is plain text, not a link: $plain"
grep -Fq '{{privacy_url}}' "$a" || fail "$a consent examples lack the privacy link placeholder"
grep -Fq "str_replace('{{privacy_url}}'" "$a" || fail "the create-form example does not replace the privacy placeholder per language"

# Execute the reference's filter against stubs: empty -> invalidated, value -> untouched.
command -v php >/dev/null || { echo "PASS (static only -- no php to run the filter)"; exit 0; }
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
{ echo '<?php'
  cat <<'PHP'
function wp_unslash($v) { return $v; }
function wpcf7_get_message($k) { return "msg:$k"; }
function add_filter() {}
class T { public $name; function __construct($n) { $this->name = $n; } }
class R { public $bad = array(); function invalidate($t, $m) { $this->bad[$t->name] = $m; } }
PHP
  sed -n '/^```php$/,/^```$/p' "$r" | sed -n '/prefix_cf7_required_hidden_fields/,/add_filter( .wpcf7_validate_hidden/p'
  cat <<'PHP'
$cases = array(
  array('your-country', array(), true), array('your-country', array('your-country' => '  '), true),
  array('your-country', array('your-country' => array('x')), true), array('your-country', array('your-country' => 'DK'), false),
  array('your-other', array(), false),
  array('your-country', array('your-country' => 'XX'), true), array('your-country', array('your-country' => 'ES'), false),
  array('your-country', array('your-country' => '0'), true), array('your-area', array('your-area' => 'anything'), false),
);
foreach ($cases as $i => $c) {
  $_POST = $c[1]; $res = new R();
  prefix_cf7_validate_hidden($res, new T($c[0]));
  if ((bool) $res->bad !== $c[2]) { echo "case $i wrong\n"; exit(1); }
  if ($c[2] && $res->bad[$c[0]] !== 'msg:invalid_required') { echo "case $i message wrong\n"; exit(1); }
}
PHP
} >"$tmp/t.php"
php -l "$tmp/t.php" >/dev/null || fail "the reference's filter does not lint"
php "$tmp/t.php" || fail "the reference's wpcf7_validate_hidden filter does not refuse an empty value"

# Run proof 1 itself: its `wp eval` body against the reference's filter, with a good filter,
# one that ignores the allowed list, and one that refuses a listed value.
proof=$(awk '/^# 1b\./{on=1} /^```$/{on=0} on' "$r" | sed -n "/eval '/,/';\{0,1\}$/p" | sed "1s/^.*eval '//; \$s/'\$//")
[ -n "$proof" ] || fail "$r has no runnable proof 1b"
cat >"$tmp/stubs.php" <<'PHP'
<?php
function wp_unslash($v) { return $v; }
function wpcf7_get_message($k) { return "msg:$k"; }
function add_filter() {}
function apply_filters($h, $r, $t) { return ($GLOBALS['cb'])($r, $t); }
class T { public $name; function __construct($n) { $this->name = $n; } }
class WPCF7_Validation { public $bad = array(); function invalidate($t, $m) { $this->bad[$t->name] = $m; } function get_invalid_fields() { return $this->bad; } }
class F { function scan_form_tags($c) { return array(new T('your-country'), new T('your-area'), new T('your-other')); } }
function wpcf7_contact_form($id) { return new F(); }
PHP
sed -n '/^```php$/,/^```$/p' "$r" | sed -n '/prefix_cf7_required_hidden_fields/,/add_filter( .wpcf7_validate_hidden/p' >>"$tmp/stubs.php"
runproof() { # runproof <callback expression>
  { cat "$tmp/stubs.php"; printf '$GLOBALS["cb"] = %s;\n%s\n' "$1" "${proof//<form-id>/1}"; } >"$tmp/p.php"
  php -d display_errors=1 "$tmp/p.php"
}
out=$(runproof '"prefix_cf7_validate_hidden"')
[ "$out" = 'OK your-country DK|ES|FR
OK your-area any' ] || fail "proof 1b on the reference's filter printed: $out"
out=$(runproof 'function ($r, $t) { if (empty($_POST[$t->name])) { $r->invalidate($t, "m"); } return $r; }')
grep -Fq 'BAD your-country accepts a value outside its list' <<<"$out" || fail "proof 1b misses a filter that ignores the list: $out"
out=$(runproof 'function ($r, $t) { if ("DK" !== ($_POST[$t->name] ?? "")) { $r->invalidate($t, "m"); } return $r; }')
grep -Fq 'BAD your-country refuses ES' <<<"$out" || fail "proof 1b misses a filter that refuses a listed value: $out"
# A theme without the helper is told so instead of dying on an undefined function.
out=$({ sed '/^function prefix_cf7_required_hidden_fields/,/^}/d; /^function prefix_cf7_validate_hidden/,/^}/d; /^add_filter/d' "$tmp/stubs.php"; echo "${proof//<form-id>/1}"; } >"$tmp/q.php"; php -d display_errors=1 "$tmp/q.php")
grep -Fq 'BAD the theme has no prefix_cf7_required_hidden_fields()' <<<"$out" || fail "proof 1b without the helper printed: $out"

# Proofs 2 to 4 run as written against a stub $WP and a theme with its own file names.
proofs=$(sed -n '/^## 5\./,$p' "$r" | awk '/^```bash$/ && !done{on=1;next} on&&/^```$/{on=0;done=1} on')
part() { awk -v n="# $1." 'index($0,"# ")==1 && /^# [0-9]b?\./{on=(index($0,n)==1)} on' <<<"$proofs"; }
mkdir -p "$tmp/th/cf7"; cd "$tmp/th"
form='[text* your-name maxlength:100]
[acceptance* a acceptance_as_validation:on] I read the <a href="%s">policy</a> [/acceptance]'
# shellcheck disable=SC2059
printf "$form\n\n" '{{privacy_url}}' >cf7/contact-form-es.html
cat >wp <<'SH'
#!/usr/bin/env bash
case "$1" in eval) printf '%s' "$FAKE_PRIVACY" ;; post) cat live ;; esac
SH
chmod +x wp; WP="$tmp/th/wp"; export WP
# shellcheck disable=SC2059
printf "$form\n" /privacidad/ >live
run_part() { bash -c "$(part "$1" | sed 's/"<form-id-es> es" "<form-id-en> en"/"1 es"/; s/<form-id>/1/g; s/<form-file>/contact-form-es/g')" 2>&1; }
[ -z "$(run_part 2)" ] || fail "proof 2 printed on a form whose tags all have maxlength: $(run_part 2)"
[ -z "$(run_part 4)" ] || fail "proof 4 reports blank lines at the end as drift: $(run_part 4)"
out=$(FAKE_PRIVACY=https://site.example/privacidad/ run_part 3); [ "$out" = 'OK es /privacidad/' ] || fail "proof 3 rejects a relative link to the right page: $out"
out=$(FAKE_PRIVACY=https://site.example/en/privacy/ run_part 3); grep -Fq MISMATCH <<<"$out" || fail "proof 3 accepts the wrong page: $out"
# An absolute link is compared whole: the same path on another host is not this site's policy.
# shellcheck disable=SC2059
printf "$form\n" https://other.example/privacidad/ >live
out=$(FAKE_PRIVACY=https://site.example/privacidad/ run_part 3); grep -Fq MISMATCH <<<"$out" || fail "proof 3 accepts a link to another host: $out"
out=$(FAKE_PRIVACY=https://other.example/privacidad/ run_part 3); [ "$out" = 'OK es https://other.example/privacidad/' ] || fail "proof 3 rejects an exact absolute link: $out"
# shellcheck disable=SC2059
printf "$form\n" /privacidad/ >live
out=$(FAKE_PRIVACY='' run_part 3); grep -Fq 'NO PRIVACY PAGE es' <<<"$out" || fail "proof 3 does not say the privacy page is unset: $out"
echo '[textarea your-message]' >>cf7/contact-form-es.html
grep -Fq your-message <<<"$(run_part 2)" || fail "proof 2 does not read a form file with its own name"
grep -Fq your-message <<<"$(run_part 4)" || fail "proof 4 misses a real difference"
echo PASS
