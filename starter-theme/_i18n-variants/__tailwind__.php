<?php
/**
 * Internationalization (i18n) Functions — Polylang variant
 *
 * Drop-in replacement for inc/i18n.php when the project was scaffolded with
 * Polylang instead of the ACF/SCF _suffix pattern. Every function below has
 * the SAME NAME AND SIGNATURE as its counterpart in i18n.php, which is the
 * whole point: templates, sections, header and footer call these helpers and
 * never get_field() directly, so swapping this file in switches the entire
 * theme's translation model without touching a single template.
 *
 * What actually changes is smaller than it looks:
 *
 *   - the current language comes from Polylang instead of ?lang / a cookie
 *   - the language switcher builds real per-language permalinks
 *   - static strings go through pll__() first, then the table below
 *
 * Field resolution is deliberately UNCHANGED. Trying `<name>_<lang>` and
 * falling back to `<name>` already does the right thing under both models:
 * on a translated post the suffixed field simply does not exist, so the
 * fallback returns the post's own value -- and the post is already the one
 * for the current language, because Polylang resolved it. On the OPTIONS
 * page the suffix does exist and is still the only thing that works, since
 * ACF options are global: there is one set of values for the whole site, not
 * one per language, and free Polylang does not translate them. Keeping one
 * code path for both is why this file is short.
 *
 * @package __STARTER_NAME__
 */

// Prevent direct access
if (!defined('ABSPATH')) {
    exit;
}

// Define supported languages
define('__STARTER___SUPPORTED_LANGS', array('en', 'es'));
define('__STARTER___DEFAULT_LANG', 'en');

/**
 * Get current language from Polylang
 *
 * Falls back to the default when Polylang is inactive or cannot resolve a
 * language -- which is also the case under WP-CLI, where there is no request
 * to derive one from.
 *
 * @return string Language code ('en' or 'es')
 */
function __starter___get_current_lang() {
    static $current_lang = null;

    if ($current_lang !== null) {
        return $current_lang;
    }

    if (function_exists('pll_current_language')) {
        $lang = pll_current_language('slug');
        if ($lang && in_array($lang, __STARTER___SUPPORTED_LANGS, true)) {
            $current_lang = $lang;
            return $current_lang;
        }
    }

    $current_lang = __STARTER___DEFAULT_LANG;
    return $current_lang;
}

/**
 * Resolve the record a template should read fields from.
 *
 * Everywhere else Polylang answers this for free: a request for /es/nosotros/
 * queries the Spanish post, and get_field() with no ID reads that post. The
 * front page and the posts page are the two exceptions, because WordPress does
 * not resolve them from the request at all -- it reads the page_on_front and
 * page_for_posts OPTIONS, and an option holds exactly one ID, which is the
 * default language's. So /es/ renders the Spanish URL, the Spanish menu and the
 * ENGLISH hero, while every inner Spanish page is correct -- which is what makes
 * it read as a content problem rather than a routing one.
 *
 * Hop to the counterpart when there is one. pll_get_post() returns null for a
 * post with no translation and false when Polylang is inactive, and both mean
 * "stay where you are".
 *
 * Templates never call this: they call get_field()/get_repeater() as always and
 * this runs underneath them. It has no counterpart in the suffix i18n.php,
 * which needs none — that model serves one post per URL.
 *
 * @internal
 * @param mixed $post_id The ID a caller passed, or false for "current".
 * @return mixed The ID to read from.
 */
function __starter___resolve_post_id($post_id) {
    if ($post_id !== false || !function_exists('pll_get_post')) {
        return $post_id;
    }

    $id = 0;
    if (is_front_page()) {
        $id = (int) get_option('page_on_front');
    } elseif (is_home()) {
        $id = (int) get_option('page_for_posts');
    }
    if (!$id) {
        return $post_id;
    }

    $translated = pll_get_post($id, __starter___get_current_lang());
    return $translated ? $translated : $id;
}

/**
 * Get field value for the current language
 *
 * @param string $field_name Base field name
 * @param mixed  $post_id    Post ID, 'option', or false for current post
 * @return mixed Field value
 */
function __starter___get_field($field_name, $post_id = false) {
    // The field plugin may be off (an update, a fresh clone): templates then print their fallbacks
    // instead of a fatal error on every page.
    if (!function_exists('get_field')) {
        return null;
    }
    $lang    = __starter___get_current_lang();
    $post_id = __starter___resolve_post_id($post_id);

    // Only meaningful for the options page -- see the file header.
    if ($lang !== __STARTER___DEFAULT_LANG) {
        $value = get_field($field_name . '_' . $lang, $post_id);
        if (!empty($value)) {
            return $value;
        }
    }

    return get_field($field_name, $post_id);
}

/**
 * Get repeater field with subfields resolved for the current language
 *
 * @param string $field_name             Base repeater field name
 * @param array  $translatable_subfields Subfield names that may have suffixed versions
 * @param mixed  $post_id                Post ID, 'option', or false for current post
 * @return array Repeater rows
 */
function __starter___get_repeater($field_name, $translatable_subfields = array(), $post_id = false) {
    if (!function_exists('get_field')) {
        return array();
    }
    $lang     = __starter___get_current_lang();
    $post_id  = __starter___resolve_post_id($post_id);
    $repeater = get_field($field_name, $post_id);

    if (!$repeater || !is_array($repeater)) {
        return array();
    }

    if ($lang === __STARTER___DEFAULT_LANG || empty($translatable_subfields)) {
        return $repeater;
    }

    foreach ($repeater as $index => $row) {
        foreach ($translatable_subfields as $subfield) {
            $translated_key = $subfield . '_' . $lang;
            if (isset($row[$translated_key]) && !empty($row[$translated_key])) {
                $repeater[$index][$subfield] = $row[$translated_key];
            }
        }
    }

    return $repeater;
}

/**
 * Get sub_field value for the current language
 *
 * Used inside have_rows() loops.
 *
 * @param string $field_name Base sub-field name
 * @return mixed Sub-field value
 */
function __starter___get_sub_field($field_name) {
    if (!function_exists('get_sub_field')) {
        return null;
    }
    $lang = __starter___get_current_lang();

    if ($lang !== __STARTER___DEFAULT_LANG) {
        $value = get_sub_field($field_name . '_' . $lang);
        if (!empty($value)) {
            return $value;
        }
    }

    return get_sub_field($field_name);
}

/**
 * Get static translation string
 *
 * Polylang's own string registry wins when the key is registered there, so a
 * client can edit these in Languages > Strings instead of in code. The table
 * below is the fallback and the seed.
 *
 * @param string $key Translation key
 * @return string Translated string
 */
function __starter___t($key) {
    $lang         = __starter___get_current_lang();
    $translations = __starter___get_translations();

    // Look the string up by the value it was REGISTERED under, which is the
    // PRIMARY language, not a hardcoded 'en'. inc/theme-setup.php registers
    // each string with pll_register_string( $key, $values[$primary_lang], ... )
    // (see commands/wp-init.md Step 6), so on a Spanish-primary project the
    // source value lives under the 'es' key. Asking pll__() for the 'en' value
    // instead never matches Polylang's registry: pll__() silently returns its
    // own argument unchanged, the block below falls through, and the table's
    // hardcoded fallback answers every call -- with no error, and a client's
    // edits under Languages > Strings permanently ignored.
    //
    // Invariant this whole lookup depends on: __STARTER___DEFAULT_LANG must
    // equal the PRIMARY / registration language, not just "Polylang's default
    // language" -- the two are conceptually different (pll_default_language()
    // is a Polylang setting; "primary" is what inc/theme-setup.php registered
    // strings under). They agree here only because commands/wp-init.md Step 5
    // sets the DEFAULT_LANG constant to the primary language every time this
    // starter is scaffolded. If that ever drifted -- DEFAULT_LANG set to
    // something other than the language strings were registered under -- this
    // lookup would silently degrade to the raw $key with no error, reintroducing
    // the exact bug this function exists to fix.
    $source = isset($translations[$key][__STARTER___DEFAULT_LANG])
        ? $translations[$key][__STARTER___DEFAULT_LANG]
        : $key;

    if (function_exists('pll__')) {
        $translated = pll__($source);
        if ($translated !== $source) {
            return $translated;
        }
    }

    if (isset($translations[$key][$lang])) {
        return $translations[$key][$lang];
    }

    // Fall back to the primary language (the one the demo was written in), then
    // to English only when the table has no primary-language entry at all.
    // While DEFAULT_LANG is still 'en' — the unscaffolded starter's value — the
    // two branches below test the same key, so the second is unreachable and
    // reads as dead code. It is not: it goes live as soon as /wp-init Step 5
    // sets DEFAULT_LANG to a non-English primary, and dropping it would leave
    // such a project with no English fallback at all.
    if (isset($translations[$key][__STARTER___DEFAULT_LANG])) {
        return $translations[$key][__STARTER___DEFAULT_LANG];
    }
    if (isset($translations[$key]['en'])) {
        return $translations[$key]['en'];
    }

    return $key;
}

/**
 * Echo static translation string (escaped)
 *
 * @param string $key Translation key
 */
function __starter___e($key) {
    echo esc_html(__starter___t($key));
}

/**
 * Check if current language matches
 *
 * @param string $lang Language code to check
 * @return bool
 */
function __starter___is_lang($lang) {
    return __starter___get_current_lang() === $lang;
}

/**
 * Get all static translations
 *
 * Registered with Polylang on init (see inc/theme-setup.php) so they appear
 * under Languages > Strings.
 *
 * @return array Translations array
 */
function __starter___get_translations() {
    return array(
        // Navigation
        'nav_home'        => array('en' => 'Home',     'es' => 'Inicio'),
        'nav_about'       => array('en' => 'About',    'es' => 'Acerca de'),
        'nav_services'    => array('en' => 'Services', 'es' => 'Servicios'),
        'nav_contact'     => array('en' => 'Contact',  'es' => 'Contacto'),

        // Common UI
        'read_more'       => array('en' => 'Read More',  'es' => 'Leer Más'),
        'learn_more'      => array('en' => 'Learn More', 'es' => 'Conocer Más'),
        'back_to_home'    => array('en' => 'Back to Home', 'es' => 'Volver al Inicio'),

        // Footer
        'footer_rights'   => array('en' => 'All rights reserved.', 'es' => 'Todos los derechos reservados.'),
        'footer_privacy'  => array('en' => 'Privacy Policy',       'es' => 'Política de Privacidad'),
        'footer_terms'    => array('en' => 'Terms of Service',     'es' => 'Términos de Servicio'),

        // Directory filter (assets/js/src/directory-filter.js)
        'directory_count'     => array('en' => '{count} results', 'es' => '{count} resultados'),
        'directory_count_one' => array('en' => '1 result',        'es' => '1 resultado'),
        'directory_clear'     => array('en' => 'Clear filters',   'es' => 'Limpiar filtros'),
        'directory_empty'     => array('en' => 'No results match these filters.', 'es' => 'Ningún resultado coincide con estos filtros.'),
        'directory_search'    => array('en' => 'Search',          'es' => 'Buscar'),
        'directory_all'       => array('en' => 'All',             'es' => 'Todos'),

        // Chrome that used to go through gettext (header, 404): gettext follows
        // the site locale, not ?lang=, and Polylang ships no .mo for the theme
        'skip_to_content' => array('en' => 'Skip to content', 'es' => 'Saltar al contenido'),
        'main_menu'       => array('en' => 'Main menu',       'es' => 'Menú principal'),
        'error_404_title' => array('en' => 'Oops! That page can’t be found.', 'es' => '¡Vaya! No se encuentra esa página.'),
        'error_404_text'  => array('en' => 'It looks like nothing was found at this location. Maybe try one of the links below or a search?', 'es' => 'Parece que no hay nada en esta dirección. Prueba alguno de los enlaces de abajo o haz una búsqueda.'),
        'error_404_categories' => array('en' => 'Most Used Categories', 'es' => 'Categorías más usadas'),
        'error_404_archives'   => array('en' => 'Try looking in the monthly archives. %1$s', 'es' => 'Prueba a buscar en los archivos mensuales. %1$s'),

        // Post, search and archive chrome (search.php, single.php,
        // template-parts/content*.php, inc/template-tags.php): same reason
        'search_results_for' => array('en' => 'Search Results for: %s', 'es' => 'Resultados de búsqueda de: %s'),
        'post_nav_previous' => array('en' => 'Previous:', 'es' => 'Anterior:'),
        'post_nav_next' => array('en' => 'Next:', 'es' => 'Siguiente:'),
        'continue_reading' => array('en' => 'Continue reading<span class="screen-reader-text"> "%s"</span>', 'es' => 'Seguir leyendo<span class="screen-reader-text"> «%s»</span>'),
        'page_links' => array('en' => 'Pages:', 'es' => 'Páginas:'),
        'edit_post' => array('en' => 'Edit <span class="screen-reader-text">%s</span>', 'es' => 'Editar <span class="screen-reader-text">%s</span>'),
        'posted_on' => array('en' => 'Posted on %s', 'es' => 'Publicado el %s'),
        'posted_by' => array('en' => 'by %s', 'es' => 'por %s'),
        'list_separator' => array('en' => ', ', 'es' => ', '),
        'posted_in' => array('en' => 'Posted in %1$s', 'es' => 'Publicado en %1$s'),
        'tagged' => array('en' => 'Tagged %1$s', 'es' => 'Etiquetas: %1$s'),
        'leave_comment' => array('en' => 'Leave a Comment<span class="screen-reader-text"> on %s</span>', 'es' => 'Deja un comentario<span class="screen-reader-text"> en %s</span>'),
        'nothing_found' => array('en' => 'Nothing Found', 'es' => 'No se encontró nada'),
        'first_post' => array('en' => 'Ready to publish your first post? <a href="%1$s">Get started here</a>.', 'es' => '¿Listo para publicar tu primera entrada? <a href="%1$s">Empieza aquí</a>.'),
        'search_no_match' => array('en' => 'Sorry, but nothing matched your search terms. Please try again with some different keywords.', 'es' => 'Lo sentimos, nada coincide con tu búsqueda. Prueba de nuevo con otras palabras.'),
        'nothing_here' => array('en' => 'It seems we can’t find what you’re looking for. Perhaps searching can help.', 'es' => 'Parece que no encontramos lo que buscas. Quizá una búsqueda te ayude.'),

        // Language switcher
        'lang_en'         => array('en' => 'English', 'es' => 'Inglés'),
        'lang_es'         => array('en' => 'Spanish', 'es' => 'Español'),

        // Add more translations as needed...
    );
}

/**
 * Generate language switch URL
 *
 * Points at the CURRENT page's counterpart in the requested language when one
 * exists -- the whole reason to use Polylang -- and falls back to that
 * language's home page when it does not. Returning the current URL with a
 * query arg, the way the _suffix model does, would be wrong here: under
 * Polylang the translated page is a different post at a different permalink.
 *
 * @param string $lang Language code to switch to
 * @return string URL
 */
function __starter___get_lang_url($lang) {
    if (!function_exists('pll_home_url')) {
        return home_url('/');
    }

    if (is_singular()) {
        $post_id = get_queried_object_id();
        if ($post_id && function_exists('pll_get_post')) {
            $translated = pll_get_post($post_id, $lang);
            if ($translated) {
                $permalink = get_permalink($translated);
                if ($permalink) {
                    return $permalink;
                }
            }
        }
    }

    return pll_home_url($lang);
}

/**
 * Menu location for the current language
 *
 * Under Polylang each location is registered ONCE, with no language suffix
 * (commands/wp-init.md Step 6), and Polylang swaps in the menu assigned to it
 * for the current language. So the answer is the bare name -- the suffix
 * i18n.php returns '<location>-<lang>', which this model never registers.
 *
 * @param string $location Base location name ('primary', 'footer')
 * @return string Registered location name
 */
function __starter___nav_location($location) {
    return $location;
}

/**
 * Give a translated page its counterpart's page template.
 *
 * WordPress picks page-{slug}.php from the slug, and a translated page has its
 * own slug by design: /es/nosotros/ looks for page-nosotros.php, does not find
 * it, and falls through to page.php -- which renders the editor's content. In a
 * theme that draws its pages from section template parts there is no editor
 * content, so the page returns 200 with a correct header, a correct footer, and
 * nothing between them. Nothing errors and the language switcher works, which is
 * why this reads as missing content rather than as a missing template.
 *
 * Sharing one slug across both languages is NOT the fix, and is worse: WordPress
 * resolves a page request by slug BEFORE any language filter runs, so /es/about/
 * serves the English post, canonical included. Keep localised slugs; move the
 * template.
 *
 * Mapping to the DEFAULT language's counterpart means a third language needs no
 * new template files at all.
 */
add_filter('template_include', function ($template) {
    if (!is_page() || !function_exists('pll_get_post') || !function_exists('pll_default_language')) {
        return $template;
    }

    // Only act when the hierarchy fell through to the generic page template.
    if (basename($template) !== 'page.php') {
        return $template;
    }

    $source = pll_get_post(get_queried_object_id(), pll_default_language());
    if (!$source || $source === get_queried_object_id()) {
        return $template;
    }

    $candidate = locate_template('page-' . get_post_field('post_name', $source) . '.php');
    return $candidate ? $candidate : $template;
});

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
