---
description: Extend the theme settings page with additional ACF fields beyond the defaults
allowed-tools: Read, Write, Edit, Bash, Grep, Glob, Agent
argument-hint: "[description of settings to add] [--force-adopted]"
---

# WP Settings — Extend Theme Settings Page

Add new fields, tabs, or sections to the theme's ACF/SCF settings page.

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

## Step 1: Read Project Context

Read `.claude/CLAUDE.md` to extract:
- **Function prefix** (e.g., `kairo_`)
- **Languages** (primary + secondary)
- **Theme directory path**

If `.claude/CLAUDE.md` does not exist, tell the user to run `/wp-init` first.

## Step 2: Read Existing Settings

Read `fields/settings.php` in the theme directory to understand:
- Existing tabs and their fields
- Field naming patterns used
- Location rules
- Current structure and organization

If the file does not exist, inform the user that the starter theme's default settings file is missing and offer to create one from scratch.

## Step 3: Get Requirements

If `$ARGUMENTS` is provided, use it as the description of what settings to add.

If `$ARGUMENTS` is empty, ask the user:
- What settings do they need to add?
- Should these go in a new tab or extend an existing tab?
- Examples: analytics codes, additional contact fields, social platforms, custom scripts, maintenance mode toggle, color overrides

## Step 4: Dispatch wp-acf Agent

Dispatch the **wp-acf** agent with these instructions:

> Update `fields/settings.php` in the theme directory to add the following settings:
>
> **Requirements from user:** <paste user requirements or $ARGUMENTS>
>
> **Rules:**
> 1. DO NOT remove or modify existing fields — only ADD new ones
> 2. If adding a new logical group, create a new Tab field to organize it
> 3. For ALL text, textarea, and wysiwyg fields, `<field_name>` with no suffix holds the
>    project's PRIMARY language, and each secondary language adds `<field_name>_<lang>`. Under
>    either `i18n strategy`: options are one set for the whole site, and Polylang never reaches
>    them. Never suffix the primary language
> 4. Follow the existing field naming convention in the file
> 5. Use appropriate field types: text, textarea, wysiwyg, image, url, true_false, select, repeater, etc.
> 6. Add helpful instructions/descriptions to fields so the client understands what each one does
> 7. All fields should have `field_` prefixed keys
> 8. Ensure the field group location rule keeps pointing to the options page
> 9. After editing the file, invalidate the group's Local JSON so the change
>    re-bootstraps (the loader skips PHP for groups that already have JSON):
>    delete `acf-json/group_settings.json` and, if the site imported it, run
>    `$WP eval "acf_delete_field_group('group_settings');"`. The next WP load
>    regenerates `acf-json/group_settings.json` from the edited PHP. This
>    discards any manual dashboard edits to the settings group — intended for a
>    code-driven change.
>
> **Existing settings.php content:**
> ```php
> <paste current file content>
> ```

## Step 4b: Regenerate Local JSON

After the agent updates `fields/settings.php` and removes the stale JSON, trigger
a bootstrap pass so the group is rewritten to `acf-json/` and stays dashboard-editable:

```bash
$WP eval "acf_get_field_groups();" >/dev/null 2>&1
$WP eval "\$g=acf_get_field_group('group_settings'); echo \$g ? 'settings OK: '.count(acf_get_fields('group_settings')).' fields' : 'MISSING';"
```

## Step 5: Print Summary

```
=== Settings Updated ===
File updated: fields/settings.php

New fields added:
  - <list of new field names>

Tab: <new or existing tab name>

The settings page will show the new fields under Appearance > Theme Settings.
```
