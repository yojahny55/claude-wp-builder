- **The accessibility audit measures that a form field shows one focus indicator (A11Y-075).** The
  rule existed only as advice in the A11Y-025/026 fix, and those two checks look for a missing
  indicator, never a second one. On a full build a text box showed two rings: its container drew
  one, and a global `:focus-visible` that loaded later turned the field's cleared outline back on.
  An audit had passed "not stacked" after looking at three other fields, and a tester found it.
  `bin/focus-probe.mjs` focuses every visible field, reads the field, the boxes around it, their
  siblings and pseudo-elements, and lists what it measured, so a report cannot claim more than that.
