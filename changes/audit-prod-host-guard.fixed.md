- **A bare request to the production host is refused, and the prompts say so.** One audit's
  security agent sent a single `curl` straight to production, outside the gate that paces
  every request for fail2ban and CrowdSec. `bin/prod-gate.sh --check-url <url>` now exits `6`
  and sends nothing when the URL is the manifest's production host (an `environments` role
  prod, `audit.last_answers.production_url`, `WP_AUDIT_PROD_HOST` or `--prod-host`) and the
  call is not inside the gate, so `prod-gate.sh --check-url "$url" && curl "$url"` guards any
  request that cannot be wrapped. `wp-audit-security`, the shared production rule and the
  dispatch prompt forbid ungated requests, one-off checks included, with a negative example.
  With no production host known it exits `1` instead of passing; `--allow-unknown` accepts that.
