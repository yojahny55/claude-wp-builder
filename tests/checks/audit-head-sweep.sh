#!/usr/bin/env bash
# The SEO audit read titles and descriptions from the database, for posts and pages only. On a
# real site of 122 URLs it missed every description the SEO plugin takes from the excerpt, every
# custom post type and archive, the site name appended to titles, two "<Type> Archive" default
# titles, and ten pages of one template sharing a fixed-phrase H1. bin/head-sweep.mjs reads the
# served pages instead. This runs it against a fixture site and pins what the agent is told.
set -euo pipefail
. "$(dirname "$0")/../lib/assert.sh"
cd "$(dirname "$0")/../.." || exit 1

tool=bin/head-sweep.mjs seo=agents/wp-audit-seo.md
[ -f "$tool" ] || fail "$tool missing"
for code in SEO-023 SEO-035 SEO-036 SEO-037 SEO-070 SEO-071 SEO-072; do
  grep -qE "^\| $code \|.*bin/head-sweep\.mjs" "$seo" || fail "$seo: $code is not measured by $tool"
done
! grep -qE '^\| SEO-03[567] \|.*postmeta' "$seo" || fail "$seo reads title or description length from the database again"
grep -Fq 'Never re-check a' "$seo" || fail "$seo lost the rule against verifying a sample"
command -v node >/dev/null || { echo "PASS (SKIP: no node, $tool not exercised)"; exit 0; }

tmp=$(mktemp -d); srv=""
trap '[ -n "$srv" ] && kill "$srv" 2>/dev/null; rm -rf "$tmp"' EXIT
cat >"$tmp/server.mjs" <<'EOF'
import http from 'node:http';
let inFlight = 0, peak = 0, other = 0;
const D = (n) => 'd'.repeat(n);
const page = (lang, title, desc, h1) => `<!doctype html><html lang="${lang}"><head>${title === null ? '' : `<title>${title}</title>`}`
  + `${desc === null ? '' : `<meta content='${desc}' name=description>`}<!-- <meta name="description" content="no"> --></head>`
  + `<body><svg><title>Icon</title></svg><script>"<h1>no</h1>"</script>${h1}</body></html>`;
const pages = {
  '/': page('es', 'Inicio de la casa', D(100), '<h1>Casa</h1>'),
  '/en/': page('en', 'Inicio de la casa', D(100), '<h1 class="a>b">Casa</h1>'),         // same texts, other language: fine
  '/limit/': page('es', `${'ñ'.repeat(59)}&amp;`, 'é'.repeat(160), '<h1><img src="x" alt="Logo"></h1>'), // at the limits, in characters
  '/long/': page('es', 't'.repeat(61), D(161), '<h1>Largo</h1>'),
  '/nodesc/': page('es', 'Sin descripción', null, '<h1>Sin</h1>'),
  '/short/': page('es', 'Corta', D(20), '<h1>Corta</h1>'),
  '/notitle/': page('es', null, D(101), '<h1>Nada</h1>'),
  '/project/': page('es', 'Projects Archive - Site', D(102), '<h1>Proyectos</h1>'),
  '/job/a/': page('es', 'Puesto A', D(103), '<h1>Aplica ahora</h1>'),
  '/job/b/': page('es', 'Puesto B', D(104), '<h1>Aplica\n <b>ahora</b></h1>'),
  '/noh1/': page('es', 'Sin H1', D(105), ''),
  '/twoh1/': page('es', 'Dos H1', D(106), '<h1>Uno</h1><h1>Dos</h1>'),
  '/dup/1/': page('es', 'Repetido', D(107), '<h1>R1</h1>'),
  '/dup/2/': page('es', 'Repetido', D(108), '<h1>R2</h1>'),
};
const srv = http.createServer((req, res) => {
  const base = `http://${req.headers.host}`;
  if (/^localhost/.test(req.headers.host)) other++;
  if (req.url === '/__stats') return res.end(JSON.stringify({ peak, other }));
  inFlight++; peak = Math.max(peak, inFlight);
  const done = (code, body, headers = {}) => setTimeout(() => { inFlight--; res.writeHead(code, headers); res.end(body); }, 30);
  const set = (list) => `<urlset>${list.map((u) => `<url><loc>${u}</loc><image:image><image:loc>${base}/img.jpg</image:loc></image:image></url>`).join('')}</urlset>`;
  const keys = Object.keys(pages);
  switch (req.url) {
    case '/sitemap_index.xml': return done(200, `<sitemapindex><sitemap><loc>${base}/page-sitemap.xml</loc></sitemap><sitemap><loc><![CDATA[${base}/type-sitemap.xml]]></loc></sitemap></sitemapindex>`);
    case '/page-sitemap.xml': return done(200, set(keys.slice(0, 7).map((k) => base + k)));
    case '/type-sitemap.xml': return done(200, set(keys.slice(7).map((k) => base + k)));
    case '/partial.xml': return done(200, set([`${base}/`, `${base}/gone/`, `${base}/moved/`, `http://localhost:${srv.address().port}/x/`]));
    case '/clean.xml': return done(200, set([`${base}/`, `${base}/en/`]));
    case '/block.xml': return done(200, set([`${base}/limited/`, `${base}/`]));
    case '/moved/': return done(301, '', { location: '/' });
    case '/limited/': return done(429, '');
    default: return pages[req.url] ? done(200, pages[req.url]) : done(404, 'no');
  }
});
srv.listen(0, '127.0.0.1', () => console.log(srv.address().port));
EOF
node "$tmp/server.mjs" >"$tmp/port" & srv=$!
for _ in $(seq 50); do [ -s "$tmp/port" ] && break; sleep 0.1; done
site="http://127.0.0.1:$(cat "$tmp/port")"

sweep() { rc=0; node "$tool" --site "$site" "$@" >"$tmp/out.json" 2>"$tmp/err" || rc=$?; }
holds() { node -e 'const d=JSON.parse(require("fs").readFileSync(process.argv[1]));
  const at=(c)=>d.findings.filter((f)=>f.check===c).map((f)=>f.resource.slice(5)).sort().join(" ");
  process.exit(eval(process.argv[2])?0:1)' "$tmp/out.json" "$1" || fail "$2 -- $(head -c 600 "$tmp/out.json")"; }

# --- the whole sitemap, every post type, the served head --------------------------------
sweep --concurrency 50
[ "$rc" = 1 ] || fail "a site with findings exited $rc, not 1: $(cat "$tmp/err")"
holds 'd.summary.total===14&&d.summary.measured===14&&d.summary.missed.length===0' "not every URL of both child sitemaps was read"
holds 'at("SEO-023")==="/nodesc/"' "SEO-023 is wrong (a commented-out tag, or an unquoted attribute)"
holds 'at("SEO-035")==="/long/"' "SEO-035 must count characters with entities decoded"
holds 'at("SEO-036")==="/long/"' "SEO-036 must count characters"
holds 'at("SEO-037")==="/short/"' "SEO-037 is wrong"
holds 'at("SEO-070")==="/dup/1/ /dup/2/"' "SEO-070 must compare inside one language only"
holds 'at("SEO-071")==="/notitle/ /project/"' "SEO-071 must report the default archive title, and an SVG title is not the page's"
holds 'at("SEO-072")==="/job/a/ /job/b/ /noh1/ /twoh1/"' "SEO-072 must report a missing, repeated and shared H1"
holds 'd.measurements.length===7&&d.measurements.every((m)=>m.population==="sitemap"&&m.total===14&&m.measured===14&&m.failing===d.findings.filter((f)=>f.check===m.check).length)' "measurements do not match the findings"
peak=$(node -e 'fetch(process.argv[1]).then((r)=>r.json()).then((s)=>console.log(s.peak))' "$site/__stats")
[ "$peak" -le 4 ] || fail "$peak requests in flight; the cap is 4"

# --- what was not read is listed, never counted as clean --------------------------------
sweep --sitemap /partial.xml
holds 'd.summary.total===4&&d.summary.measured===1&&d.measurements[0].missed.length===3' "a 404, a redirect and another host must be in missed"
other=$(node -e 'fetch(process.argv[1]).then((r)=>r.json()).then((s)=>console.log(s.other))' "$site/__stats")
[ "$other" = 0 ] || fail "a sitemap URL on another host was requested"
sweep --max 5
holds 'd.summary.measured===5&&d.summary.total===14&&d.summary.missed.length===9' "--max must leave the rest in missed"

# --- exit codes ---------------------------------------------------------------------------
sweep --sitemap /clean.xml; [ "$rc" = 0 ] || fail "a clean sitemap exited $rc"
sweep --sitemap /none.xml; [ "$rc" = 2 ] || fail "no sitemap exited $rc, not 2"
sweep --sitemap http://example.org/sitemap.xml; [ "$rc" = 64 ] || fail "a sitemap on another host exited $rc, not 64"
sweep --sitemap /block.xml --stop-on-block; [ "$rc" = 4 ] || fail "a 429 with --stop-on-block exited $rc, not 4"
printf '%s\n' / /nodesc/ >"$tmp/urls"
sweep --urls "$tmp/urls"
holds 'd.summary.population==="url-list"&&at("SEO-023")==="/nodesc/"' "--urls does not read the list"

echo PASS
