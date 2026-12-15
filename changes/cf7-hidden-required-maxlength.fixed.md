- **`wp-cf7` forms with custom listboxes, `maxlength` and the consent link.** A demo listbox
  (button plus `role="listbox"`) reaches CF7 as a `[hidden]` tag, which cannot be required, so a
  form was sent with an empty country or area the demo requires. The agent now validates those
  tags on the server with the `wpcf7_validate_hidden` filter (CF7 runs `wpcf7_validate_{type}` for
  every tag), returning the form's own `invalid_required` message, and has the visible control show
  the error. A SWV `required` rule is ruled out in the agent: the browser collects values only
  inside a `.wpcf7-form-control-wrap`, which a hidden tag lacks, so it would fail every submit.
  Text, email, tel, url and textarea tags now carry an explicit `maxlength` (it was only CF7's
  implicit 400 or 2000), and the consent line links to the privacy policy page of that form's
  language instead of being plain text. The final validation proves each with a grep or `wp eval`
  and compares `cf7/form-{lang}.html` with the live `_form`, which had drifted on both. The code
  lives in the new `skills/wp-theme-standards/references/cf7-form-contracts.md`.
