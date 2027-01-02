<?php
/**
 * Minimal bilingual layer — Polylang variant.
 *
 * Drop-in replacement for inc/i18n.php when the project was scaffolded with
 * Polylang. Same five function names and signatures as the file it replaces,
 * so no template changes.
 *
 * Note this starter's contract is deliberately smaller than __tailwind__'s:
 * five functions, not ten. Each starter's Polylang variant mirrors ITS OWN
 * i18n.php, and tests/checks/wp-polylang.sh asserts that pairing per starter
 * rather than across them.
 *
 * @package __starter__
 */

defined('ABSPATH') || exit;

/**
 * Current language, from Polylang.
 *
 * Falls back to 'en' when Polylang is inactive or cannot resolve one, which
 * includes WP-CLI, where there is no request to derive a language from.
 */
function __starter___current_lang(): string {
    static $lang = null;
    if ($lang !== null) {
        return $lang;
    }

    if (function_exists('pll_current_language')) {
        $current = pll_current_language('slug');
        if (in_array($current, ['en', 'es'], true)) {
            $lang = $current;
            return $lang;
        }
    }

    $lang = 'en';
    return $lang;
}

/**
 * Bilingual literal. Allows br/em/strong/i/b/span via wp_kses
 * (esc_html was a prior bug — it escaped <br> as literal text).
 *
 * Unchanged from the _suffix variant on purpose: these are literals passed in
 * from a template, not stored content, so Polylang has nothing to resolve.
 */
function __starter___b(string $en, string $es = ''): string {
    $value = __starter___current_lang() === 'es' && $es !== '' ? $es : $en;
    return wp_kses($value, [
        'br'     => [],
        'em'     => [],
        'strong' => [],
        'i'      => [],
        'b'      => [],
        'span'   => ['class' => true],
    ]);
}

/**
 * Read a settings-page option with bilingual fallback.
 *
 * Still suffix-based, and that is not an oversight: ACF options are global --
 * one set of values for the whole site, not one per language -- so Polylang's
 * one-post-per-language model does not reach them, and free Polylang does not
 * translate the options page. The suffix stays the only thing that works here.
 * Upgrade path, if a project needs it: register each option string with
 * pll_register_string() and read it back through pll__().
 */
function __starter___setting(string $name): string {
    // The field plugin may be off (an update, a fresh clone): templates then print their fallbacks
    // instead of a fatal error on every page.
    if (!function_exists('get_field')) {
        return '';
    }
    $lang  = __starter___current_lang();
    $value = $lang === 'es' ? (string) get_field($name . '_es', 'option') : '';
    if ($value === '') {
        $value = (string) get_field($name, 'option');
    }
    return $value;
}

/**
 * Menu location for the current language.
 *
 * Under Polylang each location is registered ONCE, with no language suffix
 * (commands/wp-init.md Step 6), and Polylang swaps in the menu assigned to it
 * for the current language -- so the answer is the bare name. The suffix
 * i18n.php returns '<location>-<lang>', which this model never registers.
 */
function __starter___nav_location(string $location): string {
    return $location;
}

/**
 * Language switcher entries, from Polylang: one row per language with label,
 * URL and active flag. pll_the_languages(raw) gives the counterpart of the
 * CURRENT page in each language (a different post at a different permalink),
 * which a ?lang= query arg cannot. Returns an empty list when Polylang is
 * inactive, so a template renders no switcher instead of fataling.
 *
 * @return array<int, array{slug: string, label: string, url: string, active: bool}>
 */
function __starter___lang_switcher(): array {
    $current = __starter___current_lang();
    $rows    = [];

    if (function_exists('pll_the_languages')) {
        $languages = pll_the_languages(['raw' => 1, 'hide_if_no_translation' => 0]);
        if (is_array($languages)) {
            foreach ($languages as $slug => $language) {
                $url = isset($language['url']) ? (string) $language['url'] : '';
                if ($url === '' && function_exists('pll_home_url')) {
                    $url = (string) pll_home_url((string) $slug);
                }
                $rows[] = [
                    'slug'   => (string) $slug,
                    'label'  => strtoupper((string) $slug),
                    'url'    => $url !== '' ? $url : home_url('/'),
                    'active' => (string) $slug === $current,
                ];
            }
        }
    }

    return $rows;
}

/**
 * hreflang x-default on every page.
 *
 * Polylang prints x-default only on the front page, and only when the default
 * language has a URL prefix, so an inner page names its translations but no
 * fallback for a visitor in neither language. Add it everywhere, pointing at
 * the default language's version of this page, and leave one Polylang or another
 * plugin already set. A page with no such version gets none.
 *
 * @internal A filter callback; templates never call it.
 */
function __starter___hreflang_x_default($hreflangs) {
    if (!is_array($hreflangs) || isset($hreflangs['x-default'])
        || !function_exists('pll_default_language')) {
        return $hreflangs;
    }
    // Polylang keys each entry by the language's w3c code (get_locale('display')),
    // cut to the part before the first "-" unless two languages OF THIS PAGE share that
    // part. So try the full code first, then its language part. The slug and the WP
    // locale are not what the list is keyed by.
    $url = '';
    $w3c = (string) pll_default_language('w3c');
    $keys = array($w3c);
    if (strpos($w3c, '-') !== false) {
        $part = substr($w3c, 0, strpos($w3c, '-'));
        // On a site with es-ES and es-MX, a page that exists in only one of them is keyed
        // "es" either way. Accept the part only if no other language of the site shares it,
        // or Polylang says this page has a version in the default language.
        $sharing = 0;
        $codes = function_exists('pll_languages_list') ? pll_languages_list(array('fields' => 'w3c')) : array();
        foreach ((array) $codes as $code) {
            if ($code === $part || strpos((string) $code, $part . '-') === 0) {
                $sharing++;
            }
        }
        $owned = $sharing < 2;
        if (!$owned && function_exists('pll_the_languages')) {
            $slug = pll_default_language();
            $all = pll_the_languages(array('raw' => 1, 'hide_if_empty' => 0));
            $owned = is_array($all) && isset($all[$slug]) && empty($all[$slug]['no_translation']);
        }
        if ($owned) {
            $keys[] = $part;
        }
    }
    foreach ($keys as $key) {
        if ($key !== '' && !empty($hreflangs[$key])) {
            $url = (string) $hreflangs[$key];
            break;
        }
    }
    // No default-language version of this page: no x-default. The home page is not its equivalent.
    if ($url !== '') {
        $hreflangs['x-default'] = $url;
    }
    return $hreflangs;
}
add_filter('pll_rel_hreflang_attributes', '__starter___hreflang_x_default');
