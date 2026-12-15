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
echo PASS
