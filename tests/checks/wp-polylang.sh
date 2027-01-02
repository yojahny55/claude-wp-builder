#!/usr/bin/env bash
set -euo pipefail
. "$(dirname "$0")/../lib/assert.sh"
require_tool php
cd "$(dirname "$0")/../.." || exit 1
. tests/checks/lib/expand-command.sh; expand_command commands/wp-header.md; wp_header=$EXPANDED
. tests/checks/lib/expand-command.sh; expand_command commands/wp-seed.md; wp_seed=$EXPANDED
. tests/checks/lib/expand-command.sh; expand_command commands/wp-finalize.md; wp_finalize=$EXPANDED
. tests/checks/lib/expand-command.sh; expand_command commands/wp-init.md; wp_init=$EXPANDED
s=skills/wp-polylang/SKILL.md
test -f "$s" || { echo "FAIL: $s missing"; exit 1; }
head -1 "$s" | grep >/dev/null -c '^---$' || { echo "FAIL: no frontmatter"; exit 1; }
grep -q '^name: wp-polylang$' "$s" || { echo "FAIL: no name in frontmatter"; exit 1; }
grep -q '^description:' "$s" || { echo "FAIL: no description"; exit 1; }

# The API contract this whole feature rests on must be documented.
for token in pll_set_post_language pll_save_post_translations \
             pll_set_term_language pll_save_term_translations \
             pll_get_post_translations 'wp eval-file'; do
  grep -q "$token" "$s" || { echo "FAIL: SKILL.md missing '$token'"; exit 1; }
done

# The failure mode the skill exists to prevent must be named explicitly.
grep -qi 'post_translations' "$s" || { echo "FAIL: does not mention the post_translations taxonomy"; exit 1; }
grep -qi 'wp-bilingual' "$s" || { echo "FAIL: does not relate itself to wp-bilingual"; exit 1; }

c=commands/wp-polylang.md
test -f "$c" || { echo "FAIL: $c missing"; exit 1; }
head -1 "$c" | grep >/dev/null -c '^---$' || { echo "FAIL: command has no frontmatter"; exit 1; }
grep -q 'allowed-tools:' "$c" || { echo "FAIL: no allowed-tools"; exit 1; }
grep -q 'argument-hint:' "$c" || { echo "FAIL: no argument-hint"; exit 1; }
for token in pll-setup.php pll-export.php pll-import.php pll-verify.php \
             'wp eval-file' wp-polylang; do
  grep -q "$token" "$c" || { echo "FAIL: command doc missing '$token'"; exit 1; }
done
grep -q 'wp plugin install polylang' "$c" || { echo "FAIL: command doc does not install Polylang"; exit 1; }

# ── Polylang i18n variants ──────────────────────────────────────────────────
# The contract test. Templates call these helpers and never get_field()
# directly, so a Polylang project works only as long as its i18n-polylang.php
# exposes EXACTLY what its own i18n.php does -- one missing helper is a fatal
# error on a real page, and one extra is a helper no template can rely on.
#
# Asserted PER STARTER, not across them: __tailwind__ and __cinematic__ have
# deliberately different contracts (ten helpers vs five), so a single global
# list would be wrong for both.
for starter in __tailwind__ __cinematic__; do
  base="starter-theme/$starter/inc/i18n.php"
  poly="starter-theme/_i18n-variants/$starter.php"

  [[ -f "$base" ]] || { echo "FAIL: $starter has no inc/i18n.php to mirror"; exit 1; }
  [[ -f "$poly" ]] || { echo "FAIL: no Polylang i18n variant for $starter"; exit 1; }

  php -l "$poly" >/dev/null 2>&1 || { echo "FAIL: the $starter Polylang variant is not valid PHP"; exit 1; }

  # The variant must NOT be shipped inside the theme tree: /wp-init copies the
  # whole starter directory, so a second file declaring the same functions
  # would ride along into every project and fatal the moment anything globs
  # inc/*.php. tests/checks/tailwind-starter.sh refuses that state outright.
  [[ ! -f "starter-theme/$starter/inc/i18n-polylang.php" ]] || {
    echo "FAIL: $starter ships a Polylang variant inside its own inc/ -- it must live in starter-theme/_i18n-variants/"
    exit 1
  }

  base_fns="$(grep -oP '^function \K[A-Za-z_0-9]+' "$base" | sort)"
  poly_fns="$(grep -oP '^function \K[A-Za-z_0-9]+' "$poly" | sort)"

  [[ -n "$base_fns" ]] || { echo "FAIL: no functions found in $starter/inc/i18n.php -- this check would be vacuous"; exit 1; }

  # The template-facing contract is what must match: every helper i18n.php
  # defines has to exist in the variant under the same name, or swapping the
  # file breaks the templates that call it.
  missing="$(comm -23 <(echo "$base_fns") <(echo "$poly_fns") | tr '\n' ' ')"
  if [[ -n "${missing// /}" ]]; then
    echo "FAIL: $starter's Polylang variant does not expose the same helpers as its i18n.php"
    echo "  only in i18n.php: $missing"
    exit 1
  fi

  # The variant may carry helpers of its own — the Polylang model needs work the
  # suffix model does not, and forcing a no-op twin into i18n.php would be a lie
  # about symmetry. Each extra must say it is not part of the contract, with
  # PHPDoc's own `@internal`, so "templates may call this" stays a decision
  # someone wrote down rather than a side effect of adding a function.
  for fn in $(comm -13 <(echo "$base_fns") <(echo "$poly_fns")); do
    awk -v fn="$fn" '
      /^\/\*\*/ { doc = ""; }
      { doc = doc $0 "\n" }
      $0 ~ "^function " fn "\\(" { if (doc ~ /@internal/) exit 0; else exit 1 }
    ' "$poly" || {
      echo "FAIL: $starter's Polylang variant adds $fn() without marking it @internal"
      echo "  Either the templates may call it — then i18n.php owes them the same"
      echo "  helper — or they may not, and its docblock has to say @internal."
      exit 1
    }
  done

  # The variant must actually consult Polylang, not just be a copy of the
  # _suffix file under a different name.
  grep -q 'pll_current_language' "$poly" || {
    echo "FAIL: the $starter Polylang variant never calls pll_current_language() -- it is not a Polylang variant"
    exit 1
  }
  # And it must degrade instead of fataling when Polylang is inactive.
  grep -q "function_exists( *'pll_current_language' *)" "$poly" || {
    echo "FAIL: the $starter Polylang variant calls Polylang without guarding for it being inactive"
    exit 1
  }
done

# /wp-init must offer the choice, and record it.
grep -q '_i18n-variants' "$wp_init" || { echo "FAIL: /wp-init never installs a Polylang i18n variant"; exit 1; }
grep -qi 'polylang' "$wp_init" || { echo "FAIL: /wp-init does not mention Polylang at all"; exit 1; }

# The two i18n models must not be described as mutually exclusive any more.
grep -q 'no WPML, no Polylang' "skills/wp-bilingual/SKILL.md" && {
  echo "FAIL: wp-bilingual still claims the plugin does not support Polylang"
  exit 1
}

# ── /wp-header: the two dispatched prompts must branch on i18n strategy ────
# The merge left Step 4's wp-template prompt and Step 6's wp-acf prompt
# suffix-shaped and unconditional. A polylang project obeying Step 4 registers
# locations Step 7 does not create. Step 6 is the opposite case: its fields are
# options, so they keep their suffix under either strategy. Each needle is scoped to its step's QUOTED lines — the only text a
# dispatched agent ever sees — so a passing prose mention elsewhere cannot
# satisfy it, and the prose is flattened so a re-wrap cannot break it. Each
# FAIL names the token to restore; a deliberate rephrase must update this
# check, the same contract as the frozen bullet labels in
# tests/checks/wp-init-tailwind.sh.
step_quotes() { # <from-step> <to-step>
  awk "/^## Step $1:/,/^## Step $2:/" "$wp_header" \
    | grep '^[[:space:]]*>' | sed 's/^[[:space:]]*>//' \
    | tr '\n' ' ' | sed 's/  */ /g'
}
for spec in "4 5" "6 7"; do
  set -- $spec
  raw=$(awk "/^## Step $1:/,/^## Step $2:/" "$wp_header")
  printf '%s\n' "$raw" | tail -1 | grep >/dev/null -c "^## Step $2:" \
    || { echo "FAIL: wp-header's Step $1 region is not terminated by its '## Step $2:' heading — every assertion scoped to it would silently degrade to a file-wide grep"; exit 1; }
done
h4=$(step_quotes 4 5)
h6=$(step_quotes 6 7)
printf '%s' "$h4" | grep >/dev/null -cF 'pll_the_languages' \
  || { echo "FAIL: wp-header's Step 4 prompt never hands the wp-template agent pll_the_languages() for the polylang switcher — under polylang the header would build a suffix-model switcher over pages that have no suffix URLs"; exit 1; }
printf '%s' "$h4" | grep >/dev/null -cF 'the bare location' \
  || { echo "FAIL: wp-header's Step 4 prompt never tells wp-template to use the bare nav location under polylang — the agent writes 'primary_' . prefix_get_current_lang(), a location Step 7 does not register on that strategy"; exit 1; }
printf '%s' "$h6" | grep >/dev/null -cF 'under `polylang` too' \
  || { echo "FAIL: wp-header's Step 6 prompt does not keep the _<lang> fields of the options page under polylang — options are one set for the whole site, Polylang never reaches them, and the header shows one language everywhere (the exception in agents/wp-acf.md)"; exit 1; }

# ── /wp-finalize must branch its checks on i18n strategy ────────────────────
# The merge left Check 2 (field _en/_es coverage), Check 4 item 5, Check 7
# item 2 and Layer 2 item 3 suffix-shaped: each one demands _es variants or
# per-language menu locations no matter the strategy, so a correct Polylang
# project fails delivery on all four. Scope each needle to its own check's
# region (on flattened prose, with a terminator proof), so a passing mention
# in another check cannot satisfy it and a re-wrap cannot break it.
fin_pair() { # <from-heading-prefix> <to-heading-prefix>
  local raw
  raw=$(awk "/^### $1/,/^### $2/" "$wp_finalize")
  printf '%s\n' "$raw" | tail -1 | grep >/dev/null -c "^### $2" \
    || { echo "FAIL: wp-finalize's '$1' region is not terminated by its '$2' heading — its assertions would silently degrade to file-wide greps"; exit 1; }
  printf '%s\n' "$raw" | tr '\n' ' ' | sed 's/  */ /g'
}
c2=$(fin_pair 'Check 2' 'Check 3')
c4=$(fin_pair 'Check 4' 'Check 5')
c7=$(fin_pair 'Check 7' 'Tailwind convention')
l2=$(fin_pair 'Demo-parity gate — Layer 2' 'Demo-parity gate — Layer 3')
printf '%s' "$c2" | grep >/dev/null -cF 'Under `polylang`, skip this item' \
  || { echo "FAIL: wp-finalize Check 2 never skips the field-variant item under polylang — it verifies _es variants that a polylang project deliberately does not have, and fails every correct delivery"; exit 1; }
printf '%s' "$c2" | grep >/dev/null -cF 'pll-verify.php' \
  || { echo "FAIL: wp-finalize Check 2 names no polylang coverage check — skipping the suffix item leaves the polylang project with nothing verifying translation coverage at delivery"; exit 1; }
printf '%s' "$c4" | grep >/dev/null -cF 'one bare location per name' \
  || { echo "FAIL: wp-finalize Check 4 still requires per-language menu locations on both strategies — under polylang the theme registers one bare location per name and the check fails it"; exit 1; }
printf '%s' "$c7" | grep >/dev/null -cF 'bare `primary`, `footer` under `polylang`' \
  || { echo "FAIL: wp-finalize Check 7 item 2 still lists only suffix menu locations — under polylang it verifies locations that were never registered"; exit 1; }
printf '%s' "$l2" | grep >/dev/null -cF 'under `polylang`: bare `primary`, `footer`' \
  || { echo "FAIL: wp-finalize Layer 2 still lists only suffix menu locations — under polylang it fails delivery on locations that were never registered"; exit 1; }

# ── /wp-init Step 0.7 must default to polylang, for SEO ────────────────────
# The suffix model serves both languages from one URL off ?lang=/cookie, so a
# crawler only ever sees the primary language and there is nowhere to store a
# translated title. It stays available as a toggle; it is not the default.
s07=$(awk '/^## Step 0.7:/,/^## Pre-Step:/' "$wp_init")
[ -n "$s07" ] || { echo "FAIL: no Step 0.7 region in commands/wp-init.md"; exit 1; }
printf '%s' "$s07" | grep >/dev/null -cF 'Default: `polylang`' \
  || { echo "FAIL: /wp-init Step 0.7 does not default to polylang — a bilingual site scaffolded on Enter gets the suffix model, whose second language cannot be indexed"; exit 1; }
printf '%s' "$s07" | grep >/dev/null -ciE 'hreflang|crawler|SEO' \
  || { echo "FAIL: /wp-init Step 0.7 states no SEO reason for the default — without it the next edit flips it back on 'what existing projects use'"; exit 1; }
printf '%s' "$s07" | grep >/dev/null -cF 'suffix' \
  || { echo "FAIL: /wp-init Step 0.7 dropped the suffix option — it is still the right choice when the second language does not need to rank"; exit 1; }
# Old projects must not be re-read as polylang: the absent-line fallback stays suffix.
grep -qF 'the project predates the choice and is' CLAUDE.md \
  || { echo "FAIL: CLAUDE.md dropped the absent-line fallback — existing suffix projects would be rebuilt as polylang"; exit 1; }
printf '%s' "$s07" | grep >/dev/null -cF '`i18n strategy` line is absent stays `suffix`' \
  || { echo "FAIL: /wp-init Step 0.7 does not say the new default governs new scaffolds only"; exit 1; }

# ── Menu import must not depend on the 'polylang' option alone ─────────────
# A location assigned only through that option, with nothing ever registered
# in the core 'nav_menu_locations' theme_mod, leaves Polylang's own frontend
# filter with nothing to override -- every language falls through to
# wp_nav_menu()'s hard-coded fallback. Measured on a real build: the fallback
# happened to look correct in the default language, which is exactly why this
# needs a standing check rather than relying on someone noticing by eye.
imp=skills/wp-polylang/scripts/pll-import.php
grep -q "get_theme_mod( 'nav_menu_locations'" "$imp" \
  || { echo "FAIL: pll-import.php's menu branch never reads the core 'nav_menu_locations' theme_mod -- it can leave every language with no working menu"; exit 1; }
grep -q "set_theme_mod( 'nav_menu_locations'" "$imp" \
  || { echo "FAIL: pll-import.php's menu branch never backfills 'nav_menu_locations' -- Polylang's filter has nothing to override on a site whose menu was assigned only through the 'polylang' option"; exit 1; }

seed=$wp_seed
grep -q "menu location assign" "$seed" \
  || { echo "FAIL: wp-seed.md's polylang menu phase never registers a location through 'wp menu location assign' -- it only writes the 'polylang' option, the same gap pll-import.php now guards against"; exit 1; }

# ── A taxonomy term's own custom fields must travel through the import ─────
# pllx_term_payload()'s 'acf' key used to be hardcoded empty: a repeater or a
# plain field attached to a term never reached its translation, silently.
lib=skills/wp-polylang/scripts/pll-lib.php
grep -q "pllx_acf_payload( \$taxonomy . '_' . \$term_id )" "$lib" \
  || { echo "FAIL: pll-lib.php's pllx_term_payload() no longer walks a term's own ACF/SCF fields"; exit 1; }
exp=skills/wp-polylang/scripts/pll-export.php
grep -Eq "'acf'[[:space:]]+=>[[:space:]]*[\$]payload\['acf'\]," "$exp" \
  || { echo "FAIL: pll-export.php builds a term item without its 'acf' payload -- pllx_term_payload() can produce one but nothing puts it on the wire"; exit 1; }
grep -q 'pllx_acf_copy_untranslated_term' "$imp" \
  || { echo "FAIL: pll-import.php's term branch never copies a term's untranslated ACF values (images, numbers, repeaters) onto the counterpart"; exit 1; }
grep -qF "pllx_acf_write( \$term_context, \$dotted, \$value, \$source_context )" "$imp" \
  || { echo "FAIL: pll-import.php's term branch never writes the translated ACF values from the manifest back onto the term counterpart"; exit 1; }

# ── The skill must document the rewrite-base pattern and the term ACF surface ─
# Both live in references/ beside SKILL.md, which names each file and when to read it.
. tests/checks/lib/flat-hit.sh
rb=skills/wp-polylang/references/taxonomies-and-rewrite-bases.md
af=skills/wp-polylang/references/acf-fields.md
il=skills/wp-polylang/references/internal-links.md
for f in "$rb" "$af" "$il"; do
  [ -f "$f" ] || { echo "FAIL: $f is missing"; exit 1; }
  grep -qF "$(basename "$f")" "$s" || { echo "FAIL: SKILL.md does not name references/$(basename "$f")"; exit 1; }
done
grep -q '^## Rewrite bases are never translated' "$rb" \
  || { echo "FAIL: $rb does not document that Polylang never translates a CPT/taxonomy rewrite base"; exit 1; }
flat_of "$rb" | grep >/dev/null -cF 'chosen by the URL already in hand, never by who is reading' \
  || { echo "FAIL: $rb does not state the rewrite-base swap must be decided from the URL, not the current reader"; exit 1; }
flat_of "$af" | grep >/dev/null -ci "taxonomy TERM's fields are a separate" \
  || { echo "FAIL: $af does not call out that a term's own fields are a separate surface from a post's"; exit 1; }

# ── The rules a later edit could drop without anything failing ──────────────
# Pinned on flattened prose, one substring per rule, so a reflow cannot break them.
sflat=$(flat_of "$s")
pin() { # <haystack> <needle> <why>
  case "$1" in *"$2"*) ;; *) echo "FAIL: $3"; exit 1 ;; esac
}
# The central rule: a save replaces the translation group, so read, merge, save.
pin "$sflat" '**replaces** the whole translation group' \
  "SKILL.md no longer warns that pll_save_post_translations() replaces the translation group -- a {source, target} save silently drops every other language"
read_line=$(grep -nF 'pll_get_post_translations( $source_id );' "$s" | sed -n 1p | cut -d: -f1 || true)
save_line=$(grep -nF 'pll_save_post_translations( $group );' "$s" | sed -n 1p | cut -d: -f1 || true)
[ -n "$read_line" ] && [ -n "$save_line" ] && [ "$read_line" -lt "$save_line" ] \
  || { echo "FAIL: SKILL.md's merge snippet no longer reads the translation group before saving it"; exit 1; }
# Menus: the option overrides a theme_mod entry it never creates.
pin "$sflat" 'That option is an override, not the assignment.' \
  "SKILL.md no longer says the 'polylang' nav_menus option only overrides an existing theme_mod location"
pin "$sflat" 'menu location assign <menu> <location>' \
  "SKILL.md no longer says to register one language's menu with 'wp menu location assign' first"
# Objects with no language, and the attachment trap in the sweep.
pin "$sflat" '`post_type => "any"` silently skips attachments' \
  "SKILL.md's no-language sweep no longer explains why it lists post types instead of using 'any'"
pin "$sflat" 'Both must print nothing.' "SKILL.md's no-language sweep no longer says what a clean result is"
# date_format / time_format are PHP formats, never prose.
pin "$sflat" 'Translating these produces garbage.' \
  "SKILL.md no longer excludes date_format and time_format from string translation"
pin "$sflat" "get_option('date_format')" \
  "SKILL.md no longer says to exclude the date formats by comparing against the option values"
# The proper-noun taxonomy and the link rules, in their reference files.
rbflat=$(flat_of "$rb")
ilflat=$(flat_of "$il")
pin "$rbflat" 'Leave such a taxonomy **out** of `pll_get_taxonomies`' \
  "$rb no longer says to leave a taxonomy of proper nouns untranslated"
pin "$ilflat" '**Same host only.**' "$il no longer limits the link-rewrite pass to the site's own host"
pin "$ilflat" '**Resolved with `url_to_postid()`.**' "$il no longer says how a link is resolved to a post"
# The scripts: path, exit codes, and the verify loop.
pin "$sflat" '${CLAUDE_PLUGIN_ROOT}/skills/wp-polylang/scripts' "SKILL.md does not give the scripts' plugin path"
pin "$sflat" 'exits `0` on success and `1` on failure' "SKILL.md does not state the scripts' exit codes"
pin "$sflat" 'stop at exit 0' "SKILL.md's verify loop does not say when to stop"
pin "$sflat" 'safe to re-run' "SKILL.md does not say pll-import.php is safe to re-run after a failure"

# ── The skill must point at code a reader can find ──────────────────────────
# It said pllx_acf_ref_id() lived in pll-import.php after the function moved to
# pll-lib.php. Every "`pllx_x()` in `pll-y.php`" claim is checked against the
# script that is supposed to define it, so the next move cannot leave one behind.
# Read flattened, so a claim wrapped across two lines is still a claim -- one file per line,
# so the end of one file and the start of the next cannot join into a claim neither makes.
skill_md=()
while IFS= read -r md; do skill_md+=("$md"); done < <(find skills/wp-polylang -name '*.md' | sort)
claims=$(for md in "${skill_md[@]}"; do flat_of "$md"; echo; done \
  | grep -oE '`pllx_[a-z0-9_]+\(\)` in `pll-[a-z0-9_-]+\.php`' | sort -u || true)
[ -n "$claims" ] || { echo "FAIL: the skill names no pllx_ helper by file -- this check would be vacuous"; exit 1; }
while IFS= read -r claim; do
  fn=$(printf '%s' "$claim" | sed -E 's/^`(pllx_[a-z0-9_]+)\(\)`.*/\1/')
  file=$(printf '%s' "$claim" | sed -E 's/.*`(pll-[a-z0-9_-]+\.php)`$/\1/')
  grep -q "^function $fn(" "skills/wp-polylang/scripts/$file" \
    || { echo "FAIL: the skill says $fn() is in $file, but $file does not define it"; exit 1; }
done <<<"$claims"

# It cited a gitignored .superpowers/ report and a fixture mu-plugin that only ever
# existed on a maintainer's own site. A user has neither, so a rule resting on them
# reads as evidence and leads nowhere.
for gone in '.superpowers' 'pll-acf-fixture.php' 'this test site' 'Task 8 report'; do
  hit=$(flat_hit "$gone" "${skill_md[@]}")
  [ -z "$hit" ] || { echo "FAIL: $hit cites '$gone', which no user of the plugin has"; exit 1; }
done

# Non-text ACF types are copied onto the counterpart (pllx_acf_copy_untranslated), not
# left "untouched by the importer" as the skill used to say -- an agent believing that
# copies them by hand, or reads a blank image on a new counterpart as expected.
hit=$(flat_hit 'untouched by the importer' "${skill_md[@]}")
[ -z "$hit" ] || { echo "FAIL: $hit still says untranslated ACF types are untouched by the importer"; exit 1; }
hit=$(flat_hit 'pllx_acf_copy_untranslated()' "${skill_md[@]}")
[ -n "$hit" ] \
  || { echo "FAIL: the skill no longer says pllx_acf_copy_untranslated() copies the untranslated ACF types"; exit 1; }
grep -q '^function pllx_acf_copy_untranslated(' "$imp" \
  || { echo "FAIL: pll-import.php no longer defines pllx_acf_copy_untranslated(), which the skill documents"; exit 1; }

# A command's plugin path must not be relative: it resolves against the user's project.
grep -qF '${CLAUDE_PLUGIN_ROOT}/skills/wp-polylang/SKILL.md' "$c" \
  || { echo "FAIL: $c does not read the skill through \${CLAUDE_PLUGIN_ROOT}"; exit 1; }

# ── The string helper must resolve its source from the primary language ────
# A hardcoded 'en' as the lookup key breaks pll__() on every non-English-primary
# project: the registry is keyed by the value pll_register_string() was given
# (the PRIMARY language, per commands/wp-init.md Step 6), so asking for 'en'
# there never matches and a client's edits under Languages > Strings are
# silently ignored.
# shellcheck disable=SC2100  # path assignment, not arithmetic
tw=starter-theme/_i18n-variants/__tailwind__.php
# Scoped to the $source assignment specifically -- a later, unrelated fallback
# in the same function legitimately defaults to 'en' when a key has no entry
# at all for the current language, which is a different concern.
src_line=$(grep -A1 '^\s*\$source = isset(\$translations\[\$key\]' "$tw" | tr '\n' ' ')
[ -n "$src_line" ] \
  || { echo "FAIL: __tailwind__.php's Polylang variant has no recognizable \$source assignment in __starter___t() to check"; exit 1; }
printf '%s' "$src_line" | grep >/dev/null -cF '__STARTER___DEFAULT_LANG' \
  || { echo "FAIL: __tailwind__.php's Polylang variant does not resolve its string source through the DEFAULT_LANG constant"; exit 1; }
printf '%s' "$src_line" | grep >/dev/null -cF "['en']" \
  && { echo "FAIL: __tailwind__.php's Polylang variant still hardcodes 'en' as the registered-string source"; exit 1; }
true

echo PASS
