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
registers none). Use it. Do **not** add a SWV `required` rule for the field with
`wpcf7_swv_create_rule()`: the schema is also sent to the browser, which collects values only
from controls inside a `.wpcf7-form-control-wrap`, and a `[hidden]` tag renders no wrap, so the
rule would fail on every submit in the browser and the form could never be sent. The filter runs
on the server only.

Seeded in the theme (the seeder of `inc/seed/cf7.php` is not the place: the filter must run on
every request), in `inc/cf7.php`:

```php
/** Names of the [hidden] tags whose demo control is required. */
function prefix_cf7_required_hidden_fields() {
    return array( 'your-country', 'your-area' ); // the names this form really has
}

function prefix_cf7_validate_hidden( $result, $tag ) {
    if ( ! in_array( $tag->name, prefix_cf7_required_hidden_fields(), true ) ) {
        return $result;
    }
    // phpcs:ignore WordPress.Security.NonceVerification.Missing -- CF7 verifies the request before validating.
    $raw   = isset( $_POST[ $tag->name ] ) ? wp_unslash( $_POST[ $tag->name ] ) : '';
    $value = is_scalar( $raw ) ? trim( (string) $raw ) : '';
    if ( '' === $value ) {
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

`cf7/form-{lang}.html` is the reference and `_form` is the live form (rule 13). They drifted on
`maxlength` and on the consent line because the seeder built the markup separately from the
file. The seeder reads the file (`file_get_contents`), so a change is made in the file and
pushed, never in the seeder alone. The only legitimate difference is the privacy URL.

## 5. Proofs to run (`$WP` as in the agent, one per form id)

```bash
# 2. no text-like tag without maxlength, in the file and in the live form (both must print nothing)
grep -ohE '\[(text|email|tel|url|textarea)\*? [^]]*\]' cf7/form-*.html | grep -v 'maxlength:'
$WP post meta get <form-id> _form | grep -oE '\[(text|email|tel|url|textarea)\*? [^]]*\]' | grep -v 'maxlength:'

# 3. the consent line of each language links to that language's page
$WP post meta get <form-id> _form | grep -oE '\[acceptance[^]]*\].*\[/acceptance\]' | grep -c '<a href="https\?://'   # 1
$WP eval 'echo prefix_cf7_privacy_url("es"), "\n", prefix_cf7_privacy_url("en"), "\n";'   # each URL appears in its form's line

# 4. file and live form agree, privacy URL aside (must print nothing)
diff <($WP post meta get <form-id> _form | sed -E 's#<a href="[^"]*"#<a href="{{privacy_url}}"#') \
     <(sed -E 's#<a href="[^"]*"#<a href="{{privacy_url}}"#' cf7/form-<lang>.html)

# 1. an empty required hidden value is refused (prints the field names, e.g. ["your-country"])
$WP eval '$_POST = array(); $f = wpcf7_contact_form(<form-id>); $r = new WPCF7_Validation();
foreach ( $f->scan_form_tags( array( "type" => "hidden" ) ) as $t ) { $r = apply_filters( "wpcf7_validate_hidden", $r, $t ); }
echo json_encode( array_keys( $r->get_invalid_fields() ) );'
```
