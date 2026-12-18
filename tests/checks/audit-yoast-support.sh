#!/usr/bin/env bash
# Yoast SEO support in /wp-audit: the option and meta checks run for Yoast with their own
# commands, the fix phase dispatches wp-audit-yoast, and the old Rank Math-only rule is gone.
set -euo pipefail
cd "$(dirname "$0")/../.."
source tests/lib/assert.sh

seo=agents/wp-audit-seo.md
ref=skills/wp-audit-seo-standards/references/yoast.md
yo=agents/wp-audit-yoast.md
perf=agents/wp-audit-performance.md
fix=skills/wp-audit-run/references/fix.md

has() { grep -F -c -- "$2" "$1" >/dev/null || fail "$1 lost: $2"; }
lacks() { if grep -F -c -- "$2" "$1" >/dev/null; then fail "$1 still has: $2"; fi; }

# The blanket rule is gone, and the new one names both plugins.
lacks "$seo" 'Rank Math option and meta checks run only when `stack.seo` is `rankmath`'
has "$seo" 'run for `rankmath` and for `yoast`'
has "$seo" 'Any other SEO plugin leaves them `N/A (stack: <name>)`'

# Each affected row carries a Yoast command with the real keys.
for k in 'wordpress-seo' 'enable_xml_sitemap' 'indexables_indexing_completed' '_yoast_wpseo_focuskw' \
         'company_or_person' 'company_logo_id' 'other_social_urls' '/sitemap_index.xml' 'enable_index_now' \
         'og_default_image' 'noindex-tax-post_tag' 'disable-date' 'breadcrumbs-enable' 'stripcategorybase' \
         'alternate_website_name' 'yoast_breadcrumb'; do
  has "$seo" "$k"
done
for c in SEO-020 SEO-021 SEO-024 SEO-025 SEO-026 SEO-029 SEO-030 SEO-032 SEO-033 SEO-034; do
  row=$(grep -F "| $c |" "$seo" | sed -n 1p)
  case "$row" in *Yoast*) ;; *) fail "$c has no Yoast command" ;; esac
  case "$row" in *'Rank Math'*) ;; *) fail "$c lost its Rank Math command" ;; esac
done

# The reference documents the same keys and is linked from the skill.
for k in 'wpseo_titles' 'wpseo_social' 'enable_xml_sitemap' 'company_logo' 'org-phone' 'title-home-wpseo' \
         'metadesc-home-wpseo' '_yoast_wpseo_title' '_yoast_wpseo_metadesc' '_yoast_wpseo_canonical' \
         '_yoast_wpseo_meta-robots-noindex' 'yoast_indexable_hierarchy' 'yoast_seo_links' 'Yoast keeps no 404 log' \
         'not by itself a finding'; do
  has "$ref" "$k"
done
has skills/wp-audit-seo-standards/SKILL.md 'references/yoast.md'

# PERF-060 / PERF-073.
has "$perf" 'yoast_primary_term'
has "$perf" 'N/A (Yoast keeps no 404 log)'

# Fix phase.
has "$fix" '`wp-audit-yoast` only when it is `yoast`'
has "$fix" 'wp-audit-rankmath` only when `stack.seo` is `rankmath`'
has "$seo" '**`wp-audit-yoast` agent**'
has skills/wp-audit-run/references/dependencies.md 'run against Yoast'

# The fixer configures only: no installs, no Rank Math, records replay.
head_model=$(sed -n 1,6p "$yo")
case "$head_model" in *'model: sonnet'*) ;; *) fail "wp-audit-yoast is not sonnet" ;; esac
lacks "$yo" '$WP plugin install'
lacks "$yo" 'wp plugin install'
has "$yo" 'plugin is-active wordpress-seo'
has "$yo" 'is never set to the same name'
has skills/wp-audit-seo-standards/references/yoast.md 'read-only: never written'
has skills/wp-audit-seo-standards/references/yoast.md '`alternate_website_name` is empty or a different name'
has "$yo" 'never installs or activates a plugin'
has "$yo" 'never suggests Rank Math'
has "$yo" 'BLOCKED: <reason>'
has "$yo" 'First Action (MANDATORY)'
has "$yo" 'option patch update wpseo_titles'
has "$yo" 'replay.json'
has "$yo" 'kind: db-option'

echo PASS
