- **`UX-008` measures whether the current menu item looks different.** The usability audit
  accepted `aria-current` in the HTML as proof that the menu marks the page, and nothing measured
  the style. A site passed on its public desktop menu while the phone drawer of its private area
  gave the current item no style, and its account menu had the attribute with no rule behind it;
  a tester found both. `bin/ux-probe.mjs` now reports `navCurrent` for every menu that links the
  page, closed drawers and dropdowns included, at each viewport. A menu behind a login the audit
  cannot enter is `UNMEASURED`, not a pass. The check is `UX-008@2`, so earlier passes are
  measured again.
