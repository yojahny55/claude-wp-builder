- **`wp-config.mjs` reads a `plugins.installed` that lists objects.** With `{ "slug": …,
  "version": … }` entries, `drift` reported every plugin as both missing and inactive and printed
  `[object Object]`, `remove-plugin` found nothing to remove, and `keep-inactive` listed the
  plugin twice.
