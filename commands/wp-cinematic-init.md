---
description: Scaffold a cinematic-scroll WordPress theme from an existing demo or from scratch. Installs cinematic-scroll-kit as a recommended skill, picks the `__cinematic__` starter, then defers to `/wp-init` with `--mode=cinematic` for the rest of the bootstrap (project info, ACF flavor, server, vhost).
allowed-tools: Read, Write, Edit, Bash, Grep, Glob, Agent
argument-hint: "--path=<dir> [--scenes <N>] [--no-hybrid] [--acf-flavor=scf|acf-pro] [--skip-kit-install] [--force-adopted]"
---

# /wp-cinematic-init

## Arguments

| Argument | Required | Meaning |
|---|---|---|
| `--path` | yes | Target WordPress install path (parent of wp-content/) |
| `--scenes` | no | Number of scenes to scaffold (default 9, min 1, max 12) |
| `--no-hybrid` | no | Disable trailing flex sections after the reel (hybrid is on by default; --no-hybrid is the only spelling) |
| `--acf-flavor` | no | Custom fields plugin, scf or acf-pro; handed to /wp-init, which asks when it is absent |
| `--skip-kit-install` | no | Skip `npx skills add` and use vendored fallback from starter-theme/__cinematic__/assets/cinematic-kit/ |
| `--force-adopted` | no | Build on an adopted site (third-party theme) on purpose; otherwise the command stops |


Use this when the demo is **not** a standard sectioned page but a cinematic scroll-driven reel: persistent video stage, N scenes that crossfade/scrub as the user scrolls, mobile autoplay-loop fork, motion-toggle, reduced-motion guard.

This command is a thin shim. It does three things and hands off:

## Adopted-site guard

Run this before anything else. This command builds a theme, sections or content on the assumption
that the theme is one this plugin scaffolded; on an adopted site (a third-party theme) it would
overwrite that theme or generate one that does not belong. `${PROJECT_PATH}` is the WordPress project
root, the directory that holds the project manifest.

```bash
bash -c 'node "${1}/bin/wp-config.mjs" require-origin "${2}"' _ "${CLAUDE_PLUGIN_ROOT}" '${PROJECT_PATH}'
```

Exit `0` continue. Exit `5` stop and print the message verbatim: `adopted site with a third-party theme:
use /wp-audit, /wp-debug or /wp-update`. If `$ARGUMENTS` contains `--force-adopted`, append it to the
call (and ignore it everywhere else): the operator chose to build on an adopted site on purpose.

## Step 0 — Detect kit

Check in order:
1. Globally-installed skill: `~/.skills/yojahny55/cinematic-scroll-kit/schemas/scene.json`
2. Project-local: `./.cinematic-kit/schemas/scene.json`
3. Vendored fallback inside the plugin: `<plugin>/starter-theme/__cinematic__/assets/cinematic-kit/schemas/scene.json`

If none found AND `--skip-kit-install` not set → run:

```bash
npx skills add yojahny55/cinematic-scroll-kit -g -y
```

If `npx skills` is unavailable, fall back to:
```bash
git clone --depth 1 https://github.com/yojahny55/cinematic-scroll-kit .cinematic-kit
```

If both fail → use vendored fallback and log: "Using vendored kit copy (offline mode). Update later by re-running `npx skills add yojahny55/cinematic-scroll-kit -g -y`, or `git pull` inside `.cinematic-kit` for the project-local clone."

## Step 1 — Hand off to /wp-init

Invoke `/wp-init --path=<path> --mode=cinematic` (add `--acf-flavor=<value>` only when it was passed here, otherwise omit it so `/wp-init` Step 0.6 asks; add `--force-adopted` when it was passed here; `--no-hybrid` stays with this command). These are exactly the flags `/wp-init` Step 0.4 parses. Because it was entered with `--mode=cinematic`, `/wp-init` does not dispatch back here and does not resolve the kit again (Step 0 above did). It owns only the shared bootstrap:
- Project name/slug/text domain/languages
- Copying `starter-theme/__cinematic__/` as the theme, placeholders, project CLAUDE.md
- Server choice (Nginx native, Docker, etc.)
- Database, custom fields plugin, theme activation

`/wp-init` returns here; continue with Step 2. It never runs the `wp-cinematic` agent, scenes, seeding or menus, and has no `/wp-section` loop for the reel.

## Step 2 — Cinematic scaffold (dispatch `wp-cinematic` agent; owned only here)

Validate `--scenes` first: an integer from 1 to 12, or absent (9). Any other value is an error: print it and stop, as `/wp-init` does for an unknown `--acf-flavor`.

Pass to the `wp-cinematic` agent:

```json
{
  "schema_path": "<resolved kit path>/schemas/scene.json",
  "project_slug": "<from /wp-init>",
  "text_domain": "<from /wp-init>",
  "languages": ["en", "es"],
  "acf_flavor": "<scf|acf-pro>",
  "scene_count": <--scenes value, an integer 1-12, default 9>,
  "hybrid": <false when --no-hybrid was passed, else true>
}
```

The agent produces every file listed in its `Outputs you produce` table.

## Step 3 — Wire and seed

1. Activate the theme via `wp theme activate <slug>`.
2. Run `wp eval-file inc/seed-cinematic.php` to populate the placeholder scenes.
3. If `wp menu location list` shows no menu assigned yet, create and assign the menus the
   reel's `nav.php` and `footer.php` render, exactly as `/wp-seed` Phase 6 (Create Menus)
   does for the project's `i18n strategy`: `primary-<lang>` and `footer-<lang>` under
   `suffix`, the bare `primary` and `footer` under `polylang`. The starter ships no menu
   seeder of its own.
4. Print next steps:
   - Replace placeholder videos: `/wp-cinematic-encode <input.mp4> --scene=N`
   - Author scene content: `/wp-cinematic-scene <n>`
   - Add trailing sections (pricing/contact): `/wp-section <name> --hybrid`
   - Preview demo: `/wp-cinematic-demo`

## Failure handling

| Symptom | Likely cause | Fix |
|---|---|---|
| `npx skills add` hangs | offline / firewall | rerun with `--skip-kit-install` |
| `Function name must not contain hyphens` | slug has `-` | confirm slug, agent converts to `_` for PHP prefix automatically — bail if it didn't |
| Black screen after first scroll | engine not loaded | check `body.has-cinematic` class in DevTools; verify `cinematic-loader.php` enqueued |
| Videos won't autoplay on mobile Safari | missing `muted` or `playsinline` | regenerate `scene.php` template part |
| `13: Permission denied` on vhost reload | SELinux on Fedora/RHEL | `restorecon -F <vhost>` (see `vhost-install` command) |

## Related commands

- `/wp-cinematic-demo` — generate or regenerate the HTML demo
- `/wp-cinematic-encode` — ffmpeg all-keyframe + 9:16 reframe
- `/wp-cinematic-scene` — author/replace a single scene
- `/wp-cinematic-seed` — re-seed all scenes from a manifest
- `/wp-section --hybrid` — add a trailing section after the reel
