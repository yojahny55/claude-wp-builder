#!/usr/bin/env bash
# The shop check counts links to published products' permalinks, not WooCommerce loop markup:
# a custom theme's own cards, a custom permalink base, host and slash differences, dedupe per
# product, zero linked still fails, and the contract wording is pinned.
set -euo pipefail
cd "$(dirname "$0")/../.."
. tests/lib/assert.sh
require_tool node php

lib=bin/lib/shop-products.mjs
tool=bin/woo-verify.mjs
php=skills/wp-woocommerce/scripts/woo-verify.php
node --check "$lib" || fail "$lib does not parse"
php -l "$php" >/dev/null || fail "$php does not lint"

# Wiring and contract wording.
need_token "$tool" "import { linkedProducts, loopMarkupIds } from './lib/shop-products.mjs';"
need_token "$tool" "linkedProducts(pages.shop.body, facts.product_urls, shopEnd)"
need_token "$tool" "none linked on the shop page"
need_token "$tool" "counted by WooCommerce loop markup"
need_token "$php" "'product_urls' => \$urls,"
need_token commands/wp-woo-verify.md "an anchor whose href is the permalink of a published product"
need_token agents/wp-audit-store.md "the shop page links to one"
need_token skills/wp-woocommerce/references/store-selectors.md "links to published products' permalinks"
need_token "$php" "'product_urls_truncated' => \$truncated,"
need_token "$tool" "facts.product_urls_truncated) line('skip', 'shop'"

# Behavior on a fixture: custom cards, a category-based permalink base, a plain ?p= one, and
# plain permalinks that are only a query (the WordPress fixture's /?product=<slug>).
out=$(node --input-type=module - "$lib" <<'JS'
import { pathToFileURL } from 'node:url';
import { resolve } from 'node:path';
const { linkedProducts, loopMarkupIds } = await import(pathToFileURL(resolve(process.argv[2])));
const page = 'https://shop.example.test/shop/';
const urls = [
  'https://shop.example.test/wholesale/food/rice-bag/',
  'https://shop.example.test/wholesale/food/oil/',
  'https://shop.example.test/?p=42',
  'https://shop.example.test/draft-like/hidden/',
];
const html = `<main>
 <article class="xx-card"><a href="/wholesale/food/rice-bag/?ref=shop#top"><img src="a.jpg"></a>
   <a href='http://other.example.test/wholesale/food/rice-bag'>again</a></article>
 <article class="xx-card"><a href="//shop.example.test/wholesale/food/oil">oil</a></article>
 <article class="xx-card"><a href="/?p=42">plain</a></article>
 <a href="/wholesale/food/">a category, not a product</a>
 <a href="/blog/rice-bag/">same slug elsewhere</a>
 <a href="mailto:a@b.test">m</a>
</main>`;
console.log('linked', linkedProducts(html, urls, page).size);
console.log('none', linkedProducts('<ul class="products"><li class="product">x</li><a href="/cart/">c</a></ul>', urls, page).size);
console.log('empty', linkedProducts(html, [], page).size);
// Plain permalinks: the permalink is only a query, on the root or under a subdirectory install.
const plain = ['http://127.0.0.1:8080/?product=fixture-mug', 'http://127.0.0.1:8080/sub/?product=tea', 'http://127.0.0.1:8080/?post_type=product&p=7'];
const plainHtml = '<a href="http://127.0.0.1:8080/?product=fixture-mug">m</a><a href="/?product=other">o</a><a href="/sub/">home</a><a href="/?post_type=product&amp;add-to-cart=7">add</a><a href="/sub/?product=tea&amp;ref=1">tea, tracked</a><a href="/?post_type=product&#038;p=7">esc_url</a><a href="/?product=fixture-mug&amp;ref=2">mug again</a>';
console.log('plain', linkedProducts(plainHtml, plain, 'http://127.0.0.1:8080/?post_type=product').size);
console.log('loop', loopMarkupIds('<li class="post-7 product type-product status-publish"></li><article class="xx-card"></article>').size);
JS
)
[ "$out" = "linked 3
none 0
empty 0
plain 3
loop 1" ] || fail "unexpected counts: $out"
echo "PASS: shop-product-links"
