# Local business procedure

Moved out of `agents/wp-audit-seo.md`, which keeps the check tables and says when to read this file.

## Contents

- [Procedure — local business checks (SEO-055 to SEO-063)](#procedure--local-business-checks-seo-055-to-seo-063)

### Procedure — local business checks (SEO-055 to SEO-063)

1. **Run the applicability gate first.** If the site is not a local business, report every
   local check as `N/A` (`not_applicable`) and exclude them from the score. Do not report an absent
   address on a SaaS brochure site.
2. **Determine the business type before anything else.** SEO-056's map and SEO-057's
   address checks do not apply to a service-area business. When the signals contradict
   each other, report the type as `undetermined` and run only SEO-055, SEO-058, SEO-060,
   SEO-061 and SEO-063; SEO-059 and SEO-062 still run where their own preconditions hold.
3. **Read the options once**, not per check:
   `$WP option get rank-math-options-titles --format=json` (Rank Math's local values live
   inside it: `knowledgegraph_name`, `local_address`, `phone_numbers`, `opening_hours`,
   `geo`) and `$WP option get rank_math_modules --format=json`.
4. **Take the schema from the rendered head**, reusing the snapshot the rendered-head
   procedure already captured. Parsing the theme's PHP misses everything Rank Math emits.
5. **Normalize before comparing** for SEO-057, following the skill. An unnormalized
   comparison reports `+34 900 00 00 00` and `900000000` as a discrepancy, which mutes the
   check.
6. **End the local section of the report with the limitations list** from the skill. The
   business profile, the reviews, the real local-pack position and third-party citation
   accuracy are all off-site; a report that omits this implies a completeness the audit
   does not have.
