- **`/wp-update` installs translation packs that were never installed.** Step 4 only ran
  `wp language … update --all`, which refreshes packs already on disk and never installs a missing
  one. A plugin whose site-locale pack was absent (or published after the plugin) stayed
  untranslated while WP-CLI answered `Translations are up to date` and wp-admin → Updates still
  listed it, so the run reported translations done when they were not. Step 4 now installs what
  `wp_get_translation_updates()` returns through `Language_Pack_Upgrader`, the same path as the
  wp-admin button, and reports `pending=0` (or the slugs left, or
  `pending=unknown` when the update API did not answer).
