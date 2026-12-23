- **`/wp-debug` finds its permissions fix.** The command named `bin/wp-env-setup.sh` by a relative
  path, which resolves against the user's project, where that file does not exist.
