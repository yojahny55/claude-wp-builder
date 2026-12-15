- **Deterministic CSS leak check in the parity gate.** New `bin/css-leak-check.mjs` reads a
  theme's component CSS sources (nested rules, `@layer`, `@media`, `@apply` as one opaque
  declaration) and fails when the same class rule, in the same media context and state, is
  defined in two files with different values and neither is scoped to its page, or when a
  base scoped under a page class now outranks its own unscoped modifiers (`.page-x .tile`
  against `.tile--wide`). A bare rule against a scoped override in another file is a warning.
  `/wp-finalize`'s collision scan (parity gate, Layer 1, item 2) used to be a paragraph asking
  the model to grep for it; on a real multi-page build the scan missed about ten leaks (collapsed
  logos, a play button 43px off, wrong phone padding) that were then found by hand over days,
  because a grep cannot tell `.page-x .cert` from `.cert`. The css rules reader moved from
  `css-contour-lint.mjs` into `bin/lib/css-rules.mjs` so both lints share it, and `wp-tailwind`
  now says to write page-specific rules under the page's body class, with their modifiers,
  from the first line.
  Values compare as written apart from decimals: rem and px are one unit only while the root
  font-size is the browser's 16px (a fluid root is detected, including through a custom
  property, and reported); media queries always count rem at 16px; `!important` is part of
  the value and an `!important` modifier is reported as outranked only when the
  base is `!important` too.
