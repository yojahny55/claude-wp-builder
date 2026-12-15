#!/usr/bin/env bash
# Target size: the a11y audit failed anything under 44x44 read from CSS, which is WCAG 2.5.5
# (AAA), while the AA criterion (2.2, 2.5.8) is 24x24. On a real build the nav items, footer
# social icons and the breadcrumb home link measured under 24 and were never flagged as the
# AA failure they were, while 44px advice drowned the report. 24x24 is the failing
# threshold, measured in a browser at desktop and mobile; 44x44 is advice. The fix grows the
# hit area with padding plus an equal negative margin, so the text does not move.
set -euo pipefail
cd "$(dirname "$0")/../.."
. tests/checks/lib/expand-command.sh; expand_command commands/wp-header.md; wp_header=$EXPANDED
fail() { echo "FAIL: $*"; exit 1; }

a=agents/wp-audit-a11y.md
grep -Fq '| A11Y-028 | Target smaller than 24x24 |' "$a" || fail "$a A11Y-028 does not fail at 24x24"
grep -Fq 'Only a control that misses **fails** (WCAG 2.2 AA 2.5.8)' "$a" || fail "$a does not name 2.5.8 as the failing threshold"
grep -Fq 'desktop (1440) **and** mobile (390)' "$a" || fail "$a does not measure at desktop and mobile"
grep -Fq 'report it as INFO advice, never as a finding' "$a" || fail "$a still treats 44x44 as a finding"
grep -Fq 'min 44x44px | WARNING' "$a" && fail "$a still fails targets under 44x44"
grep -Fq '| Touch target size | Smaller than 24x24 CSS pixels fails' skills/wp-audit-standards/SKILL.md \
  || fail "wp-audit-standards still sets 44x44 as the threshold"
# UX-009 is the spacing between action elements. The size threshold is A11Y-028's alone: when
# UX-009 restated it, one 20px control was reported twice, under two codes, against the
# usability skill's own rule that the accessibility code wins.
ux9=$(grep -E '^\| UX-009 ' skills/wp-audit-ux-standards/SKILL.md || true)
[ -n "$ux9" ] || fail "the usability catalog lost UX-009"
grep -Fq 'A target smaller than 24×24 is `A11Y-028`, not this row' <<<"$ux9" \
  || fail "UX-009 does not hand target size to A11Y-028"
grep -Eq 'fails per WCAG 2\.5\.8|44×44' <<<"$ux9" \
  && fail "UX-009 restates a target-size threshold that A11Y-028 owns"
grep -Fq 'equal negative margin' skills/wp-responsive/SKILL.md || fail "wp-responsive lacks the no-move fix"

# The generators of the three measured offenders.
grep -Fq 'renders at least 24x24 at desktop and mobile' "$wp_header" || fail "/wp-header nav items have no 24x24 rule"
grep -Fq 'renders at least 24x24 at desktop and mobile' commands/wp-footer.md || fail "/wp-footer social icons have no 24x24 rule"
# The rankmath agent keeps no CSS: Step 12 hands it to a reference, which must carry the fix.
for f in skills/wp-audit-seo-standards/references/rankmath-theme-breadcrumbs.md skills/wp-audit-seo-standards/references/breadcrumbs.md; do
  grep -Fq 'margin: -4px;' "$f" || fail "$f breadcrumb links do not reach 24x24"
done
grep -Fq 'references/rankmath-theme-breadcrumbs.md' agents/wp-audit-rankmath.md \
  || fail "agents/wp-audit-rankmath.md Step 12 does not point at the breadcrumb reference that carries the 24x24 CSS"

echo PASS
