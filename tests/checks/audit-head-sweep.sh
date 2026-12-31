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
for code in SEO-023 SEO-035 SEO-036 SEO-037 SEO-070 SEO-071 SEO-072 SEO-073; do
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
// The breadcrumb. `crumbs` are links above the page, `ld` the paths of its BreadcrumbList.
const trail = (h1, crumbs, { ld, lang = 'es', wrap = 'nav class="site-breadcrumb"' } = {}) => page(lang, h1, D(90),
  `<div class="page has-breadcrumbs"><a href="/other/">Menu</a><${wrap}><div><a href="/">Home</a></div>${crumbs.map((c) => `<a href='${c}'>c</a>`).join('')}</${wrap.split(' ')[0]}><a href="/lots/port/">Next</a></div>${
    ld ? `<script type="application/ld+json">${JSON.stringify({ '@graph': [{ '@type': 'BreadcrumbList', itemListElement: ld.map((item, i) => ({ position: i + 1, item })).reverse() }] })}</script>` : ''}<h1>${h1}</h1>`);
const trails = {
  '/lots/': trail('Lots', []), '/lots/beer/': trail('Beer', ['/lots/']), '/lots/port/': trail('Port', ['/lots/']), '/blog/': trail('Blog', []),
  '/lots/beer/off/': trail('Off', ['/lots/', '/lots/port/', '/lots/beer/off/']),                       // the URL is in beer, the trail in port
  '/en/lots/beer/': trail('Beer en', [], { lang: 'en-US' }),
  '/en/lots/beer/off/': trail('Off en', ['/en/lots/port/'], { lang: 'en-US', wrap: 'ol aria-label="Breadcrumb"' }),
  '/lots/beer/ok/': trail('Ok', ['/lots/', '/lots/beer/', '/lots/beer/ok/'], { ld: ['/', '/lots/beer/', '/lots/beer/ok/'] }),
  '/lots/beer/short/': trail('Short', ['/lots/']),                                                     // a shorter trail of the same branch
  '/blog/post/': trail('Post', ['/blog/category/news/'], { ld: ['/', '/blog/'] }),                     // a longer one
  '/blog/other/': trail('Other', ['/category/news/']),                                                 // terms with a base of their own
  '/shop/item/oak/': trail('Oak', ['/shop/chairs/']),                                                  // /shop/item/ is not a page
  '/en/shop/': trail('Shop en', [], { lang: 'en' }), '/en/shop/pine/': trail('Pine', ['/en/port/'], { lang: 'en' }), // only the language in common
  '/pt/shop/pine/': trail('Pinho', ['/pt/port/'], { lang: 'en' }), '/pt/shop/': trail('Loja', [], { lang: 'en' }),    // a slug that is not the lang
  // Terms at the root: beer and port each have a page whose URL and trail agree, so `off` is between two branches.
  '/beer/': trail('Root beer', []), '/port/': trail('Root port', []), '/beer/ok/': trail('Root beer ok', ['/beer/']),
  '/port/ok/': trail('Root port ok', ['/port/']), '/beer/off/': trail('Root off', ['/port/']),
  // /news/ is such a branch and /blog/ is not: a post under its category is two bases, not a wrong branch.
  '/news/': trail('News', []), '/news/local/': trail('Local', ['/news/']), '/blog/third/': trail('Third', ['/news/']),
  '/news/oak/': trail('Oak news', ['/chairs/']),                                                       // nothing confirms /chairs/
  '/schema/off/': trail('Schema off', ['/tables/'], { ld: ['/', '/catalog/', '/schema/off/'] }),
  '/schema/home/': trail('Schema home', ['/tables/'], { ld: ['/', '/schema/home/'] }),
  '/none/': page('es', 'None', D(91), '<h1>None</h1><div class="page has-breadcrumbs"><a href="/lots/port/">Next</a></div>'),
};
// The same site in a folder: /site/ is the home, so it is not a branch two URLs share.
Object.assign(trails, { '/site/blog/': trail('Site blog', []), '/site/blog/post/': trail('Site post', ['/site/category/news/']),
  '/site/lots/beer/': trail('Site beer', []), '/site/lots/beer/off/': trail('Site off', ['/site/lots/port/']) });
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
    case '/trails.xml': return done(200, set(Object.keys(trails).filter((k) => !k.startsWith('/site/')).map((k) => base + k)));
    case '/site/sitemap.xml': return done(200, set(Object.keys(trails).filter((k) => k.startsWith('/site/')).map((k) => base + k)));
    case '/clean.xml': return done(200, set([`${base}/`, `${base}/en/`]));
    case '/block.xml': return done(200, set([`${base}/limited/`, `${base}/`]));
    case '/moved/': return done(301, '', { location: '/' });
    case '/limited/': return done(429, '');
    default: { const body = pages[req.url] ?? trails[req.url]; return body ? done(200, body) : done(404, 'no'); }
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
holds 'd.measurements.length===8&&d.measurements.every((m)=>m.population==="sitemap"&&m.total===14&&m.measured===14&&m.failing===d.findings.filter((f)=>f.check===m.check).length)' "measurements do not match the findings"
peak=$(node -e 'fetch(process.argv[1]).then((r)=>r.json()).then((s)=>console.log(s.peak))' "$site/__stats")
[ "$peak" -le 4 ] || fail "$peak requests in flight; the cap is 4"

# --- the breadcrumb against the URL and the schema ---------------------------------------
# A product filed under two terms had its URL under one and its trail under the other, and the
# audit passed the page because a trail and a BreadcrumbList were present.
sweep --sitemap /trails.xml
holds 'at("SEO-073")==="/beer/off/ /en/lots/beer/off/ /lots/beer/off/ /schema/off/"' "SEO-073 must report a trail that leaves the branch of its URL or of its schema, and nothing else"
holds 'd.findings.filter((f)=>f.check==="SEO-073").map((f)=>f.severity).sort().join()==="INFO,INFO,WARNING,WARNING"' "a wrong branch is WARNING; a schema that differs, or two paths with no first segment in common, is INFO"
holds 'd.findings.every((f)=>f.ownership===(f.check==="SEO-073"?"code":"content"))' "a breadcrumb is fixed in code, a text by its author"
holds 'd.pages.find((p)=>p.resource==="page:/none/").crumb_parent===null' "a wrapper class was read as a trail"

sweep --sitemap /site/sitemap.xml
holds 'at("SEO-073")==="/site/lots/beer/off/"' "the folder WordPress is installed in was compared as a branch"

# A trail that agrees today can still disagree tomorrow: the code half is SEO-074.
grep -qE '^\| SEO-074 \|.*(permalink|URL)' "$seo" || fail "$seo has no SEO-074 row"
for words in 'get_the_terms' 'two terms' 'INFO while no'; do
  grep -Fq "$words" <<< "$(grep -F 'SEO-074' "$seo")" || fail "$seo: SEO-074 does not say '$words'"
done
grep -Fq 'prefix_main_term' skills/wp-audit-seo-standards/references/breadcrumbs.md || fail "the breadcrumb recipe lost the shared term function"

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
