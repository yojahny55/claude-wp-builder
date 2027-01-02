#!/usr/bin/env bash
# Catalog gaps that forced auditors to invent ids: CLS, INP, Content-Security-Policy,
# and a soft-404 check that probes more than one path shape on more than one host.
set -euo pipefail
cd "$(dirname "$0")/../.."

fail() { echo "FAIL: $1"; exit 1; }
need() { grep -qF -- "$2" "$1" || fail "$1 lacks: $2"; }

perf=agents/wp-audit-performance.md
sec=agents/wp-audit-security.md
geo=agents/wp-audit-geo.md
std=skills/wp-audit-geo-standards/references/surface-templates.md

grep -qE '^\| PERF-068 \|' "$perf" || fail "PERF-068 (CLS) not tabulated"
grep -qE '^\| PERF-069 \|' "$perf" || fail "PERF-069 (INP) not tabulated"
need "$perf" "layout-shift"
need "$perf" "hadRecentInput"
need "$perf" "interactionId"
need "$perf" "UNMEASURED"

grep -qE '^\| SEC-044 \|' "$sec" || fail "SEC-044 (CSP) not tabulated"
need "$sec" "content-security-policy"
need "$sec" "production only"
need "$sec" "needs the public URL"

need "$geo" "Procedure — soft-404 shapes"
for t in "made-up top-level" "nested path" "near-prefix" "redirect_guess_404_permalink" ".php" ".html" "apex" "www" "apex-to-"; do
  grep -qi -- "$t" <(sed -n '/Procedure — soft-404 shapes/,/Procedure — rendered-head/p' "$geo") \
    || grep -qi -- "${t#made-up }" <(sed -n '/Procedure — soft-404 shapes/,/Procedure — rendered-head/p' "$geo") \
    || fail "$geo soft-404 procedure lacks: $t"
done
need "$geo" "one passing shape does not pass"
need "$std" "redirect_guess_404_permalink"
# A cut slug that redirects to its own post had no verdict: it was failed, or waved through. It is
# INFO under its own resource, so accepting it never hides a real soft 404 (`resource: site`).
need "$geo" 'INFO with `resource: near-prefix-redirect`'
need "$geo" 'a real soft 404 (`resource: site`) still opens'

# SEC-005 and SEC-010 run as written. They matched an empty parameter default and the digits in
# SVG path data, so every clean theme had a CRITICAL or a WARNING to dismiss by hand.
pattern() { sed -n "/^\*\*$1 /,/^- Pass/s/^- Pattern: \`\([^\`]*\)\`.*/\1/p" "$sec"; }
hits() { [ "$(grep -cE -- "$1" <<<"$2" || true)" -gt 0 ]; }
p5=$(pattern SEC-005); p10=$(pattern SEC-010)
[ -n "$p5" ] && [ -n "$p10" ] || fail "$sec: the SEC-005 or SEC-010 pattern cannot be read"
while IFS= read -r l; do hits "$p5" "$l" || fail "SEC-005 misses: $l"; done <<'EOF'
$api_key = 'abc123';
$password="hunter2";
$config['client_secret'] = 'abc123';
  'api-key' => 'abc123',
EOF
while IFS= read -r l; do ! hits "$p5" "$l" || fail "SEC-005 reports: $l"; done <<'EOF'
function send( string $token = '' ) {
$secret = "";
$password = get_option( 'x' );
<label><?php esc_html_e( 'Password', 'demo' ); ?></label>
EOF
while IFS= read -r l; do hits "$p10" "$l" || fail "SEC-010 misses: $l"; done <<'EOF'
chmod( $dir, 0777 );
chmod -R 777 wp-content
mkdir( $dir, 0777, true );
fs.chmodSync(dir, 0o777);
fs.chmod(dir, 0o777);
define( 'FS_CHMOD_DIR', 0777 );
$perm = 0777;
    0777, true );
const MODE = 0o777;
chmod 1777 /tmp/x
EOF
while IFS= read -r l; do ! hits "$p10" "$l" || fail "SEC-010 reports: $l"; done <<'EOF'
<path d="M10.0777 4.2l0777 3"/>
chmod( $dir, 0755 );
$price = 777;
EOF
need "$sec" 'Never in `.svg` or minified files'

# archive bases are read, never assumed
need skills/wp-audit-seo-standards/SKILL.md "category_base"
need skills/wp-audit-seo-standards/SKILL.md "tag_base"
if grep -rn 'example.com/category/"' skills agents >/dev/null 2>&1; then
  fail "a hardcoded /category/ URL is back"
fi

echo PASS
