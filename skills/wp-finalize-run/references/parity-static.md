# /wp-finalize — Demo-parity gate — Layer 1 (static)

`commands/wp-finalize.md` sends the run here at Demo-parity gate — Layer 1. Follow it in order; nothing in it is optional background.

Layer 1 of the 3-layer demo-parity gate (static / theme-file level). Runs against the theme's CSS, templates, and the manifest produced by `/wp-normalize` (`section.backgrounds`, `section.fonts`, `section.block`). Every check below is **critical** — a FAIL here blocks delivery.

1. **Undefined `var(--x)` scan** — `critical`

   Grep all theme CSS for `var(--` usages. For each custom property referenced, verify a matching definition exists in a `:root { }` block or `@theme { }` block (Tailwind starter). List any `var(--x)` used with no matching definition — these render as the property's fallback (or nothing) in the browser, silently breaking colors/spacing/fonts.

   **PASS** if every `var(--x)` resolves. **FAIL** with file:line and the undefined property name.

2. **CSS collision scan** — `critical`

   Run the tool over the theme's CSS source directory (the one holding `components/*.css`; `--exclude <path-part>` leaves out a part built into its own bundle, such as an intranet):

   ```bash
   node "${CLAUDE_PLUGIN_ROOT}/bin/css-leak-check.mjs" <theme>/assets/css/src [--base <shared-file>]... [--exclude <path-part>]...
   ```

   It reads nested CSS, `@layer` and `@media` (the same class in a different media query is not compared) and reports, with both file:line, the property and both values:
   - **collision** (FAIL): the same simple class selector, same media context and state, in two files with different values for the same property, where neither rule has a scoping ancestor (`.page-x .cert`, `body.page-x .cert`).
   - **modifier** (FAIL): in one file, a base scoped under a page class and its modifier or state left bare (`.page-x .tile` and `.tile--wide`, `.tile.is-open`): scoping the base alone raises its specificity over its own modifiers. Scope the modifier with its base.
   - **WARN**: a bare rule in one file against a scoped rule for the same class in another. It is the correct base-plus-override pattern when every page that uses the class has its own scoped rule, and a leak onto any page that does not; read the markup before dismissing it (`--strict` makes it a FAIL).

   **IMPORTANT nuance, unchanged:** a shared component class used under **different page-scoped parents** (e.g. `.sp-services .accordion` vs `.condos .accordion`) is **correct usage, not a collision**, and so is a bare rule in a shared base file (`shared`, `common`, `base`, `buttons`, `layout`, or a file named with `--base`) overridden under a page scope. The tool never compares two scoped rules, identical values (`.125rem`, `0.125rem` and `2px` are one value), or @font-face and @keyframes. It compares property names as written, so `padding` against `padding-left` is not seen: when the page still differs from the demo, check shorthands by hand.

   **PASS** if the tool exits 0. **FAIL** listing its FAIL lines; a WARN goes in the report with the verdict on each.

3. **Font parity** — `critical`

   For every `font-family` used in theme CSS: verify it is either (a) bundled — a matching `@font-face` declaration exists AND the referenced font file is present under `assets/fonts/`, or (b) an intentional system-font stack (e.g. `-apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif`) with no `@font-face` expected.

   Then, in reverse: for every `@font-face` recorded in the manifest's `section.fonts` (captured from the demo by `/wp-normalize`), verify a carried counterpart `@font-face` exists in the theme CSS with the file present in `assets/fonts/`.

   **PASS** if every used font resolves and every demo font was carried over. **FAIL** listing missing font files or demo fonts dropped during build.

4. **Background-image presence** — `critical`

   For every `background:url()` / `background-image:` entry recorded in the manifest's `section.backgrounds` (captured from the demo), verify it is present in the theme CSS as a transcribed `background:url()` rule, or seeded as an ACF image field on that section.

   **PASS** if every demo background is accounted for. **FAIL** listing which section's background was dropped.

5. **Nav-contract match** — `critical`

   Read the header CSS (`.nav`, `.nav__menu`, `.nav__item`, etc. — see the nav-class contract in `skills/wp-theme-standards/SKILL.md`). For each class the header CSS targets, verify the class appears in the actual `wp_nav_menu()` walker output (check `inc/` for a custom `Walker_Nav_Menu` or the `wp_nav_menu` args' `menu_class`/`items_wrap`).

   **PASS** if every CSS-targeted nav class exists in the walker output. **FAIL** listing CSS classes with no matching walker output (dead selectors — usually the sign the walker was never updated to match the CSS).

**PASS** if all 5 static checks pass. **FAIL** listing every offending check with its details — do not stop at the first failure, collect all of them so the user gets one full punch list.
