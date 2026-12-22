- **The 24px hit test waits for stylesheets that arrive after `load`.** `bin/target-hit-test.mjs`
  waited a fixed 300 ms, so on a page whose script adds a stylesheet later, a panel that sheet hides
  was still covering the controls and they were reported as blocked. It now waits until no
  stylesheet is in flight, for 5 seconds at most, and lists the page as unmeasured when one never
  arrives.
