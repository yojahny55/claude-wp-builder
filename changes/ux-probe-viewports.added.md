- **`bin/ux-probe.mjs --viewports` takes widths and sizes.** The probe measured at a fixed
  390 / 768 / 1440, so a project targeting 360 on mobile (or 1366 on desktop) got numbers
  for sizes nobody uses. `--viewports 360,1366` or `mobile=360x780,desktop=1366x768` now sets
  them (a width is named by its class, so probes that filter on `mobile` or `desktop` still
  match), the report records the sizes in `viewports`, a duplicate class is refused with the
  fix, and the default is unchanged. `wp-audit-ux` passes the flag when the project declares
  its own sizes.
