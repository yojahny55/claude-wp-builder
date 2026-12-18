/**
 * Which published products a shop page lists, counted from its links.
 *
 * A theme is free to print its own product cards, so the markup of WooCommerce's loop
 * (`li.product`, `post_class()`) says nothing about whether a shop lists products. What a shopper
 * can do is follow a link to a product: count the anchors whose href is the permalink of a
 * published product, whatever the permalink base (`/product/<slug>/`, `/<category>/<slug>/`, a
 * plain `?p=<id>`). Never match by a URL pattern; match the real permalink set WordPress gives.
 */

/**
 * A URL as comparable keys: no scheme, host, fragment or trailing slash. `path` drops the query
 * (a card's `?ref=` must not hide the product) except a plain `?p=<id>` on the site root; `full`
 * keeps the query, its parameters sorted, because plain permalinks are only a query
 * (`/?product=<slug>`, `/?post_type=<type>&p=<id>`).
 */
export function urlKeys(href, base) {
  let u;
  try {
    u = new URL(href, base);
  } catch {
    return null;
  }
  if (u.protocol !== 'http:' && u.protocol !== 'https:') return null;
  let path = u.pathname;
  try {
    path = decodeURI(path);
  } catch {
    // keep the raw path
  }
  path = path.replace(/\/+$/, '') || '/';
  const params = [...u.searchParams].filter(([, v]) => v !== '').sort(([a, x], [b, y]) => (a === b ? (x < y ? -1 : x > y ? 1 : 0) : a < b ? -1 : 1));
  const id = u.searchParams.get('p');
  const short = path === '/' && id && /^\d+$/.test(id) ? `/?p=${id}` : path;
  const full = params.length ? `${path}?${new URLSearchParams(params).toString()}` : path;
  return { path: short, full, query: params.length > 0, base: path, params };
}

/** The `path` key of a URL (see urlKeys), or null when it is not an http(s) URL. */
export function normalizeUrl(href, base) {
  const k = urlKeys(href, base);
  return k ? k.path : null;
}

/** The `href` of every anchor in the HTML, in order. */
export function anchorHrefs(html) {
  const out = [];
  for (const m of html.matchAll(/<a\b[^>]*?\shref\s*=\s*(?:"([^"]*)"|'([^']*)')/gi)) out.push((m[1] ?? m[2]).trim().replace(/&(?:amp|#0*38|#x0*26);/gi, '&'));
  return out;
}

/** Distinct published products the page links to: the set of matched normalised permalinks. */
export function linkedProducts(html, permalinks, pageUrl) {
  // A permalink with a query (plain permalinks, also under a subdirectory install) is matched by
  // its path and its own parameters, which a link may extend (`&ref=`, `&add-to-cart=`); any other
  // permalink by its path, so tracking parameters on a card's link do not hide it either.
  const wanted = new Set();
  const byQuery = new Map(); // path -> [{ key, params }]
  for (const p of permalinks) {
    const k = urlKeys(p, pageUrl);
    if (!k) continue;
    if (k.query) {
      if (!byQuery.has(k.base)) byQuery.set(k.base, []);
      byQuery.get(k.base).push({ key: k.full, params: k.params });
    } else if (k.path !== '/') wanted.add(k.path);
  }
  const found = new Set();
  for (const href of anchorHrefs(html)) {
    const k = urlKeys(href, pageUrl);
    if (!k) continue;
    if (wanted.has(k.path)) {
      found.add(k.path);
      continue;
    }
    const have = new Set(k.params.map(([n, v]) => `${n}=${v}`));
    const hit = (byQuery.get(k.base) ?? []).find((c) => c.params.every(([n, v]) => have.has(`${n}=${v}`)));
    if (hit) found.add(hit.key);
  }
  return found;
}

/** Diagnostic fallback: ids of the products WooCommerce's own loop markup prints (`post_class()`). */
export function loopMarkupIds(html) {
  const ids = new Set();
  for (const m of html.matchAll(/class="([^"]*)"/g)) {
    const cls = ` ${m[1]} `;
    const id = cls.match(/ post-(\d+) /);
    if (id && cls.includes(' type-product ')) ids.add(id[1]);
  }
  return ids;
}
