- **`wp-config.mjs drift` reads a `plugins.installed` that lists objects.** A manifest with
  `{ "slug": …, "version": … }` entries reported every plugin as both missing and inactive, and
  printed `[object Object]` for each.
