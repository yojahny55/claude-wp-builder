- **The browser suite names a wrong `WP_AUDIT_SUITE_NODE_MODULES` before it touches the host.** The
  path was checked after the time-to-first-byte sample and the scaffold, so on a host that never
  answers the operator waited up to a minute to read it, with a half-made suite left on disk.
