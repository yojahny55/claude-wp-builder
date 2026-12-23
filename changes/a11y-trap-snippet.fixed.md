- **The audit's own focus-trap fix let Tab out of the overlay.** The example that `/wp-audit`
  applies for A11Y-031 (critical) chose the first and last control with `offsetParent`. That is
  `null` on a visible `position: fixed` control, so such a control was left out of the round, and
  it is set on a `visibility: hidden` link and on what a closed `<details>` holds, so the trap
  waited on a last control that never takes the focus. The example now uses the same test as the
  starter theme's mobile menu, and Shift+Tab from a heading focused on open stays inside too.
