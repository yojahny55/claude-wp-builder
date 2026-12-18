/**
 * Which published products a shop page lists, counted from its links.
 *
 * A theme is free to print its own product cards, so the markup of WooCommerce's loop
 * (`li.product`, `post_class()`) says nothing about whether a shop lists products. What a shopper
 * can do is follow a link to a product: count the anchors whose href is the permalink of a
 * published product, whatever the permalink base (`/product/<slug>/`, `/<category>/<slug>/`, a
 * plain `?p=<id>`). Never match by a URL pattern; match the real permalink set WordPress gives.
 */

/** A URL as a comparable key: no scheme, host, query, fragment or trailing slash; `?p=<id>` kept. */
export function normalizeUrl(href, base) {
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
  const id = u.searchParams.get('p');
  return path === '/' && id && /^\d+$/.test(id) ? `/?p=${id}` : path;
}

/** The `href` of every anchor in the HTML, in order. */
export function anchorHrefs(html) {
  const out = [];
  for (const m of html.matchAll(/<a\b[^>]*?\shref\s*=\s*(?:"([^"]*)"|'([^']*)')/gi)) out.push((m[1] ?? m[2]).trim());
  return out;
}

/** Distinct published products the page links to: the set of matched normalised permalinks. */
export function linkedProducts(html, permalinks, pageUrl) {
  const wanted = new Set();
  for (const p of permalinks) {
    const k = normalizeUrl(p, pageUrl);
    if (k && k !== '/') wanted.add(k);
  }
  const found = new Set();
  for (const href of anchorHrefs(html)) {
    const k = normalizeUrl(href, pageUrl);
    if (k && wanted.has(k)) found.add(k);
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
