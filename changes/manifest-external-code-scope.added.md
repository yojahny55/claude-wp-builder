- **`code_scope.external` for own plugins kept in another repo.** An adopted manifest could
  only call a plugin editable or read-only, so an own plugin installed into the site by a
  copy script or a zip was either edited in a copy the next install overwrites or treated as
  vendor code. The optional third list takes a path or `{ path, repo, install }`; an old
  manifest validates unchanged and a path in two lists is an error. Audits read the list with
  the other two and report its findings as `Fix: manual`, `Owner: <repo>`, and the fix phase
  never writes there. Detection cannot know it, so `wp-config.mjs code-scope <project>
  external <path> [--repo=..] [--install=..]` records it (`--unset` drops it); `refresh` and
  `adopt --replace` keep it.
