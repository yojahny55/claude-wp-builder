- **`/wp-update` no longer misses plugin updates that need the new core.** WordPress hides a
  plugin version whose `Requires at least` is newer than the installed core, so the plugin list
  showed `none`, the plugin pass ran, core moved afterwards, and wp-admin then offered an update
  the run never saw. The preflight now asks the plugin directory for every plugin with no update
  listed and shows the ones *waiting for core*; any core change in the run triggers a second
  plugin and theme pass; what still waits, and the PHP each new version needs, goes in the report.
