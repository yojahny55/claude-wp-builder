- **A demo's fluid root `font-size` is no longer rounded by the build.** A demo scaled in rem
  has `html{font-size:calc(100vw / 24.375)}`; Tailwind v4's Lightning CSS minifies it to
  `html{font-size:4.10256vw}`, so every rem moved by a fraction of a pixel and text wrapped
  differently from the demo. `wp-tailwind-system` (`references/breakpoints.md`) and the
  `wp-tailwind` agent now say to keep the division in a custom property
  (`--rem-phone: calc(100vw / 24.375)`, `html{font-size:var(--rem-phone)}`), which the
  minifier leaves alone, and `bin/tailwind-native-check.sh` fails a source stylesheet whose
  `html` or `:root` font-size holds a `calc()` of one `vw` length and a number, alone or inside `clamp()`/`min()`/`max()`.
