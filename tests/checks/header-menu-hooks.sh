#!/usr/bin/env bash
# The tailwind starter's initMobileMenu finds the button and the panel by class. /wp-header did
# not name those classes, and its demo skeleton uses others, so a generated header could carry a
# button that opened nothing. The classes are read from the script here, not listed: renaming one
# there without telling the header build fails this check.
set -euo pipefail
cd "$(dirname "$0")/../.."
. tests/lib/assert.sh

js=starter-theme/__tailwind__/assets/js/src/index.js
hooks=$(sed -n '/^const initMobileMenu = /,/^};$/p' "$js" | sed -n "s/.*document\.querySelector('\.\([a-z-]*\)').*/\1/p")
[ "$(printf '%s\n' "$hooks" | grep -c .)" = 2 ] \
  || fail "initMobileMenu in $js no longer finds its two elements by class: ${hooks//$'\n'/ }"

for doc in template-dispatch css-routing; do
  ref=skills/wp-header-run/references/$doc.md
  # Only the quoted prompt reaches the agent.
  prompt=$(grep '^>' "$ref")
  for hook in $hooks; do
    printf '%s\n' "$prompt" | grep >/dev/null -cF "\`$hook\`" \
      || fail "the prompt in $ref does not name \`$hook\`, the class initMobileMenu looks for"
  done
done

need_token skills/wp-header-run/references/template-dispatch.md 'Never write a second menu script' \
  "the header prompt no longer forbids a second menu script"
# setOpen may be edited to the demo's own class, and WordPress serves the compiled bundle.
need_token commands/wp-header.md 'references/menu-script.md' \
  "commands/wp-header.md does not send the run to menu-script.md after the header build"
need_token skills/wp-header-run/references/menu-script.md 'run buildwp' \
  "/wp-header does not compile index.js after the header build changed it"
echo PASS
