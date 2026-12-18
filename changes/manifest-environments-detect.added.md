- **Production is detected from the sync tool, and a clone-only re-audit answer stops being
  reused once it exists.** A site whose IX WP EnvSync plugin knew production still had no
  `environments` entry, so `/wp-audit` stored `clone_only: true` and offered it back after the
  site went live. `adopt`, `refresh` and `drift` now read the plugin's `ixes_envs` option inside
  the site's PHP (only name, url and a stated role leave it, never a token) and print the exact
  `env-set` command for each environment the manifest lacks; `adopt --dry-run --json` lists them
  as `environments_proposed` and `wp-config.mjs env-detect` prints just those. Nothing is
  written without the operator. The re-audit reuse step invalidates a stored `clone_only: true`
  (or null production URL) when `environments` holds a `prod` entry and offers its URL instead.
