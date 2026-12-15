# CF7 form contracts: custom controls, maxlength, consent link, drift

`agents/wp-cf7.md` sends you here for four cases. Each ends in a command whose output proves it.
Verified against Contact Form 7 6.2 (`includes/submission.php`, `modules/hidden.php`,
`modules/text.php`, `modules/acceptance.php`).

## Contents

1. A custom listbox carried into CF7 as `[hidden]`
2. `maxlength` on every text-like tag
3. The consent line links to the privacy policy of that form's language
4. Reference files and the live form must not drift
5. Proofs to run

## 1. A custom listbox carried into CF7 as `[hidden]`

A demo listbox (a `button` plus a `role="listbox"` list) cannot be a CF7 `[select]`, so the
value travels in `[hidden your-country id:your-country]` and the demo's script writes the
chosen value into it. A `[hidden]` tag has no required form (`[hidden*]` is not a thing), so a
form whose demo requires that choice is accepted with the value empty.

How CF7 validates: `Submission::validate()` runs the SWV schema, then
`apply_filters( "wpcf7_validate_{$type}", $result, $tag )` for every tag, so the filter for a
hidden tag is `wpcf7_validate_hidden` (verified in `includes/submission.php`; the hidden module
registers none). Use it. A `[hidden]` tag renders no `.wpcf7-form-control-wrap`, so CF7's script
has nowhere to show a per-field message for it (verified in `includes/js/index.js`: the script's
only call to `wpcf7.validate` is on `change` of a control inside a
`.wpcf7-form-control-wrap[data-name]`; a submit goes straight to the server). The server filter
is the hook CF7 runs for each tag, and the visible control shows the error itself (below).

Seeded in the theme (the seeder of `inc/seed/cf7.php` is not the place: the filter must run on
every request), in `inc/cf7.php`:

```php
/**
 * The [hidden] tags whose demo control is required: name => allowed values, or null for any
 * non-empty value. List the demo's options (country codes, area slugs) so a posted value that
 * is not one of them is refused too.
 */
function prefix_cf7_required_hidden_fields() {
    return array(
        'your-country' => array( 'DK', 'ES', 'FR' ), // what the listbox script writes, not the labels
        'your-area'    => null,
    );
}

function prefix_cf7_validate_hidden( $result, $tag ) {
    $fields = prefix_cf7_required_hidden_fields();
    if ( ! array_key_exists( $tag->name, $fields ) ) {
        return $result;
    }
    // phpcs:ignore WordPress.Security.NonceVerification.Missing -- CF7 verifies the request before validating.
    $raw   = isset( $_POST[ $tag->name ] ) ? wp_unslash( $_POST[ $tag->name ] ) : '';
    $value = is_scalar( $raw ) ? trim( (string) $raw ) : '';
    $allowed = $fields[ $tag->name ];
    if ( '' === $value || ( null !== $allowed && ! in_array( $value, $allowed, true ) ) ) {
        $result->invalidate( $tag, wpcf7_get_message( 'invalid_required' ) );
    }
    return $result;
}
add_filter( 'wpcf7_validate_hidden', 'prefix_cf7_validate_hidden', 10, 2 );
```

`invalid_required` is the form's own message, so each language shows its translation.

The server rejects the submit, but CF7's script puts the per-field message next to the control
inside a `.wpcf7-form-control-wrap[data-name]`, which a hidden tag does not have: the visitor
sees only the response notice. The visible control shows the error itself, in the theme's form
script, from the invalid field list CF7 returns:

```js
document.addEventListener('wpcf7invalid', (e) => {
  const form = e.target;
  for (const f of e.detail.apiResponse.invalid_fields || []) {
    const btn = form.querySelector(`[data-hidden-field="${f.field}"]`); // the listbox button
    if (!btn) continue;
    btn.setAttribute('aria-invalid', 'true');
    let tip = btn.parentElement.querySelector('.wpcf7-not-valid-tip');
    if (!tip) {
      tip = document.createElement('span');
      tip.className = 'wpcf7-not-valid-tip';
      tip.id = `${f.field}-error`;
      btn.parentElement.appendChild(tip);
    }
    tip.textContent = f.message;
    tip.setAttribute('role', 'alert');
    btn.setAttribute('aria-describedby', tip.id);
  }
});
```

The listbox script clears `aria-invalid` and the tip when it writes a value. The button carries
`data-hidden-field="<hidden tag name>"`; the style of `.wpcf7-not-valid-tip` is the theme's.

## 2. `maxlength` on every text-like tag

CF7 applies its own ceiling (400 for text, email, url and tel, 2000 for textarea) when the tag
names none, so an unset field is never unlimited, but the limit is then an accident of the
plugin and not a decision. Write one on each tag, in CF7 syntax, unless the demo's own
`maxlength` attribute says otherwise (the demo wins):

| Tag | `maxlength` |
|---|---|
| `[text]` name, company, subject, city | `100` (subject `150`) |
| `[email]` | `254` (the address length limit) |
| `[tel]` | `30` |
| `[url]` | `2048` |
| `[textarea]` message | `2000` |

Example: `[email* your-email id:your-email class:contact-form__input maxlength:254 placeholder "..."]`.
`[select]`, `[acceptance]`, `[hidden]` and `[submit]` take none.

## 3. The consent line links to the privacy policy of that form's language

A consent line that is plain text names a policy the visitor cannot open. It links, in every
language. The stored form carries the placeholder `{{privacy_url}}` and the seeder replaces it
per language, because a URL is an environment value and the language decides which page:

```html
[acceptance* your-acceptance acceptance_as_validation:on] I have read the <a href="{{privacy_url}}" target="_blank" rel="noopener">privacy policy</a> [/acceptance]
```

```php
function prefix_cf7_privacy_url( $lang ) {
    $page = (int) get_option( 'wp_page_for_privacy_policy' );
    if ( $page && function_exists( 'pll_get_post' ) ) {
        $page = (int) pll_get_post( $page, $lang ) ?: $page;
    }
    $url = $page ? get_permalink( $page ) : '';
    return $url ?: get_privacy_policy_url(); // the default-language page when no translation exists
}
// in the seeder, per language, before saving:
$form_body = str_replace( '{{privacy_url}}', esc_url( prefix_cf7_privacy_url( $lang ) ), $form_body );
```

Link text and target are translated like every other label. A new-tab link carries the notice
the theme gives other `target="_blank"` links. If there is no privacy page yet, create or flag
it; do not leave the placeholder in the live form.

## 4. Reference files and the live form must not drift

`cf7/form-{lang}.html` (a theme with several forms: `cf7/<name>-form-{lang}.html`) is the reference and `_form` is the live form (rule 13). They drifted on
`maxlength` and on the consent line because the seeder built the markup separately from the
file. The seeder reads the file (`file_get_contents`), so a change is made in the file and
pushed, never in the seeder alone. The only legitimate difference is the privacy URL.

## 5. Proofs to run (`$WP` as in the agent, one per form id)

```bash
# 2. no text-like tag without maxlength, in the file and in the live form (both must print nothing)
grep -ohE '\[(text|email|tel|url|textarea)\*? [^]]*\]' cf7/*.html | grep -v 'maxlength:'
$WP post meta get <form-id> _form | grep -oE '\[(text|email|tel|url|textarea)\*? [^]]*\]' | grep -v 'maxlength:'

# 3. each language's form carries exactly that language's privacy URL (a relative link is compared by its path, an
# absolute one whole, so a link to another host fails; prints OK, the mismatch, or that the site has no privacy page set)
for pair in "<form-id-es> es" "<form-id-en> en"; do set -- $pair
  want=$($WP eval '$p = (int) get_option( "wp_page_for_privacy_policy" ); if ( $p && function_exists( "pll_get_post" ) ) { $p = (int) pll_get_post( $p, "'$2'" ) ?: $p; } echo $p ? esc_url( get_permalink( $p ) ) : "";')
  got=$($WP post meta get $1 _form | grep -oE '\[acceptance[^]]*\].*\[/acceptance\]' | grep -oE 'href="[^"]*"' | sed -E 's/^href="(.*)"$/\1/')
  [ -n "$want" ] || { echo "NO PRIVACY PAGE $2: wp_page_for_privacy_policy is not set; the form links to [$got]"; continue; }
  case $got in /[!/]*) want=$(sed -E 's#^https?://[^/]+##' <<<"$want") ;; esac
  [ "$want" = "$got" ] && echo "OK $2 $want" || echo "MISMATCH $2 want=[$want] got=[$got]"
done

# 4. file and live form agree, privacy URL aside (must print nothing). `$( )` drops the blank lines at
# the end: WP-CLI adds one and an editor adds another, and neither is a difference.
diff <(printf '%s\n' "$($WP post meta get <form-id> _form | sed -E 's#<a href="[^"]*"#<a href="{{privacy_url}}"#')") \
     <(printf '%s\n' "$(sed -E 's#<a href="[^"]*"#<a href="{{privacy_url}}"#' cf7/<form-file>.html)")

# 1. an empty required hidden value is refused (prints the field names, e.g. ["your-country"])
$WP eval '$_POST = array(); $f = wpcf7_contact_form(<form-id>); $r = new WPCF7_Validation();
foreach ( $f->scan_form_tags( array( "type" => "hidden" ) ) as $t ) { $r = apply_filters( "wpcf7_validate_hidden", $r, $t ); }
echo json_encode( array_keys( $r->get_invalid_fields() ) );'
# 1b. the allowed list is enforced and accepts every value in it (prints one OK line per field with
# the values it accepts; any BAD line is a failure). Compare the printed values with the demo's.
$WP eval '$f = wpcf7_contact_form(<form-id>);
if ( ! function_exists( "prefix_cf7_required_hidden_fields" ) ) {
    echo $f->scan_form_tags( array( "type" => "hidden" ) ) ? "BAD the theme has no prefix_cf7_required_hidden_fields(): nothing lists the allowed values\n" : "OK no hidden tags\n";
    return;
}
$req = prefix_cf7_required_hidden_fields();
foreach ( $f->scan_form_tags( array( "type" => "hidden" ) ) as $t ) {
    if ( ! array_key_exists( $t->name, $req ) ) { continue; }
    $refused = function ( $v ) use ( $t ) {
        $_POST = array( $t->name => $v );
        $r = apply_filters( "wpcf7_validate_hidden", new WPCF7_Validation(), $t );
        return array_key_exists( $t->name, $r->get_invalid_fields() );
    };
    $list = $req[ $t->name ];
    $bad = null !== $list && ! $refused( "__not_an_option__" ) ? array( "accepts a value outside its list" ) : array();
    foreach ( (array) $list as $v ) { if ( $refused( $v ) ) { $bad[] = "refuses $v"; } }
    echo ( $bad ? "BAD" : "OK" ) . " {$t->name} " . ( $bad ? implode( ", ", $bad ) : ( null === $list ? "any" : implode( "|", $list ) ) ) . "\n";
}'
```
