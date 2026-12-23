- **The tailwind starter's open mobile menu keeps the keyboard focus.** The menu closed on
  Escape, but Tab walked out of it into the page it covered, so every new theme shipped the
  defect that the accessibility audit reports as A11Y-031 (critical). Tab and Shift+Tab now go
  round the menu button and the links that can be seen, read again on every key press. Only a
  menu that covers the page (it, its header or its drawer is `position: fixed` or `absolute`)
  does this; one that pushes the content down does not. No markup, class or style changed, and existing themes are untouched.
