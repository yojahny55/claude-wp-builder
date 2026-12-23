# /wp-header — Step 7.5

`commands/wp-header.md` sends the run here at Step 7.5, when the header build touched the theme's menu script or found none.

## The agent changed `assets/js/src/index.js`

The demo's menu opens with a class of its own, so `setOpen` was edited. `bin/tailwind-rebuild.sh`
compiles CSS only and WordPress serves the bundle in `assets/js/dist/`: until it is compiled, the
site keeps the old script and the menu button opens nothing.

```bash
npm --prefix <theme-dir> run buildwp
```

A non-zero exit is a failed step, not a warning. Without `<theme-dir>/node_modules`, say in the
summary that the bundle was not rebuilt and name the command. Add `assets/js/src/index.js` to the
summary's file list.

## The agent reported `WARNING: no menu script in this theme`

Every remaining step still runs. In the summary, replace the "Responsive navigation" line with:

```
  - MENU BUTTON HAS NO SCRIPT: the theme has no assets/js/src/index.js; the mobile menu does not open yet
```
