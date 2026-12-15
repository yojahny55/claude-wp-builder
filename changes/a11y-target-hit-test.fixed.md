- **A11Y-028 confirms a small target by hit test.** The audit measured targets with
  `getBoundingClientRect()`, as axe's `target-size` does, so a control whose hit area is enlarged
  by an absolutely positioned `::before`/`::after` (already tappable at 24x24) was reported as
  failing; on one real audit of a whole list only one control really failed. The new
  `bin/target-hit-test.mjs` scrolls each candidate into view and calls `document.elementFromPoint`
  on the 24px square centred on it (centre, edge midpoints, inscribed-circle corners, so round
  controls pass); only a control that misses is reported, with the points and what answered.
  Points outside the viewport are not probed, a miss is retried at other scroll positions so a
  sticky header does not fail a control, scrolling is instant so `scroll-behavior: smooth` is not
  probed mid-scroll, and open shadow roots are walked. A parked skip link, a control clipped by an `overflow:hidden` drawer, an iframe, a non-ok page
  or a full-screen overlay (`--dismiss`/`--hide`), and what a page longer than 60 screens loads
  further down, are listed as unmeasured or `blocked_by`, never
  as failing. `UX-009` spacing is unchanged: it measures the gap
  between boxes and has no size threshold.
