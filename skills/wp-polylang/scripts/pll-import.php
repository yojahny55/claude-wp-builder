<?php
/**
 * Write a translated manifest back through the Polylang API.
 *
 * Usage: wp eval-file pll-import.php <translated.json> [dry-run]
 *
 *   dry-run  validate, print what would be created or modified, write nothing
 *
 * The whole file is validated before the first write. Counterparts are created
 * published, mirroring the source status, so writing half of them and finding
 * the problem at item 30 is not acceptable.
 *
 * No rollback is needed on a mid-run failure: hashes are recorded only after a
 * successful write, so re-running resumes where it stopped. For posts that
 * means after the parent fixup below, not after the inline write -- a child
 * whose parent could not be resolved must stay dirty so the next run retries
 * it, otherwise it sits at the site root forever with nothing to notice.
 */

require_once __DIR__ . '/pll-lib.php';

// The ACF reference subsystem -- pllx_acf_ref_id(), pllx_ref_norm(), pllx_ref_may_write(),
// pllx_ref_claim(), pllx_repoint_internal_url() and pllx_repoint_acf_refs() -- lives in
// pll-lib.php, beside the path walker and writer it now shares a traversal with.
//
// It moved there to be testable. This file runs a whole import at top level and cannot be
// required, so anything defined here is reachable only by running an import against a real
// site by hand. tests/fixtures/wp/acf-refs.php exercises the re-pointing pass directly,
// with real Polylang translation groups, which is the only way to prove that a nested
// reference resolves to the right counterpart and that an editor's edit to one row is not
// read as an edit to another.


list( $manifest_path ) = pllx_args( 1, 'pll-import.php <translated.json>' );

pllx_require_polylang();

// KSES strips tags from post_content on save for any user without
// unfiltered_html. Measured on this test site it is NOT registered under
// `wp eval-file` (current user is 0 and the filter is absent), but that is an
// environment fact, not a guarantee: a wrapper that runs this as a real
// low-privilege user would silently strip markup out of every translated post
// -- the same shape as the unslashing bug, corruption with no error.
// Removed explicitly rather than relied upon. This is process-local; each
// `wp eval-file` is its own process, so nothing is left changed on the site.
if ( function_exists( 'kses_remove_filters' ) ) {
	kses_remove_filters();
}

if ( ! is_readable( $manifest_path ) ) {
	pllx_fail( "Cannot read manifest '$manifest_path'." );
}

$manifest = json_decode( file_get_contents( $manifest_path ), true );
if ( ! is_array( $manifest ) ) {
	pllx_fail( 'Manifest is not valid JSON: ' . json_last_error_msg() );
}

foreach ( array( 'source_lang', 'target_lang', 'items' ) as $key ) {
	if ( ! isset( $manifest[ $key ] ) ) {
		pllx_fail( "Manifest is missing '$key'." );
	}
}

$source = $manifest['source_lang'];
$target = $manifest['target_lang'];
pllx_require_langs( $source, $target );

if ( ! is_array( $manifest['items'] ) ) {
	pllx_fail( "Manifest 'items' is not a list." );
}

// ── Validate every item before writing anything ─────────────────────────────
$errors = array();

// Every id in a manifest is meaningful on exactly one site. pll-export.php
// records home_url() so that applying a manifest somewhere else -- a staging
// copy, a second install, a colleague's machine -- is refused instead of
// overwriting whatever content happens to occupy those ids here.
if ( empty( $manifest['site_url'] ) ) {
	$errors[] = "manifest has no 'site_url', so it was not produced by pll-export.php";
} elseif ( untrailingslashit( $manifest['site_url'] ) !== untrailingslashit( home_url() ) ) {
	$errors[] = sprintf(
		"manifest was exported from '%s' but this site is '%s'; ids are not portable between sites",
		$manifest['site_url'],
		home_url()
	);
}

foreach ( $manifest['items'] as $i => $item ) {
	foreach ( array( 'id', 'kind', 'hash', 'fields' ) as $key ) {
		if ( ! isset( $item[ $key ] ) ) {
			$errors[] = "item $i is missing '$key'";
		}
	}
	if ( isset( $item['kind'] ) && ! in_array( $item['kind'], array( 'post', 'term', 'string', 'menu' ), true ) ) {
		$errors[] = "item $i has unknown kind '{$item['kind']}'";
	}
	if ( isset( $item['fields'] ) && ! is_array( $item['fields'] ) ) {
		$errors[] = "item $i has a non-object 'fields'";
	}
	if ( isset( $item['kind'] ) && 'post' === $item['kind'] ) {
		if ( empty( $item['source_id'] ) || ! get_post( $item['source_id'] ) ) {
			$errors[] = "item $i references post {$item['source_id']}, which does not exist";
		} elseif ( ! empty( $item['target_id'] ) ) {
			// target_id decides which post gets OVERWRITTEN -- title, content,
			// excerpt, type, status and translation group all come from the
			// source. Existence alone is not a safe check: one wrong digit in
			// an AI-generated manifest would silently convert an unrelated
			// live page into a translation of this source and orphan its real
			// counterpart. Polylang's own group is the only authority on which
			// post is legitimately this source's counterpart.
			$known    = pll_get_post_translations( (int) $item['source_id'] );
			$expected = isset( $known[ $target ] ) ? (int) $known[ $target ] : 0;
			if ( (int) $item['target_id'] !== $expected ) {
				$errors[] = sprintf(
					"item $i names target_id %d for post %d, but Polylang says %s; refusing to overwrite an unrelated post",
					(int) $item['target_id'],
					(int) $item['source_id'],
					$expected ? "its $target counterpart is $expected" : "it has no $target counterpart"
				);
			}
		}
	}
	if ( isset( $item['kind'] ) && 'term' === $item['kind'] ) {
		$term = empty( $item['taxonomy'] ) || empty( $item['source_id'] )
			? null
			: get_term( $item['source_id'], $item['taxonomy'] );
		// get_term() returns NULL (not a WP_Error) for a nonexistent term id on
		// a valid taxonomy -- is_wp_error() alone lets that case through.
		if ( empty( $item['taxonomy'] ) || empty( $item['source_id'] ) || ! $term || is_wp_error( $term ) ) {
			$errors[] = "item $i references a term that does not exist";
		} elseif ( ! empty( $item['target_id'] ) ) {
			// Same reasoning as the post branch above.
			$known    = pll_get_term_translations( (int) $item['source_id'] );
			$expected = isset( $known[ $target ] ) ? (int) $known[ $target ] : 0;
			if ( (int) $item['target_id'] !== $expected ) {
				$errors[] = sprintf(
					"item $i names target_id %d for term %d, but Polylang says %s; refusing to overwrite an unrelated term",
					(int) $item['target_id'],
					(int) $item['source_id'],
					$expected ? "its $target counterpart is $expected" : "it has no $target counterpart"
				);
			}
		}
	}
}

if ( $errors ) {
	foreach ( $errors as $e ) {
		pllx_warn( $e );
	}
	pllx_fail( sprintf( '%d validation error(s); nothing was written.', count( $errors ) ) );
}

// ── Dry run: report the plan and stop before the first write ────────────────
// The flag is a bare word because `wp eval-file` refuses a `--flag` it does not know.
// Everything above only reads, so a dry run has validated exactly what a real run would.
global $args;
if ( in_array( 'dry-run', is_array( $args ) ? $args : array(), true ) ) {
	$plan = array( 'create' => 0, 'update' => 0 );
	foreach ( $manifest['items'] as $item ) {
		$kind = $item['kind'];
		if ( 'string' === $kind ) {
			$value = isset( $item['fields']['value'] ) ? $item['fields']['value'] : '';
			if ( '' === $value ) {
				pllx_info( "would-skip Polylang string {$item['id']} (empty translated value)" );
				continue;
			}
			// Not mirrored: the write path also skips a string whose id no longer matches a
			// registered Polylang string, or when PLL_MO is unavailable. Counted as an update here.
			$verb = 'update';
			$what = 'Polylang string ' . $item['id'] . ' (assumes the string is still registered)';
		} elseif ( 'menu' === $kind ) {
			// Mirror the write path's lookup (read-only): reuse by target_id or by the derived name.
			$src_menu = wp_get_nav_menu_object( (int) $item['menu_id'] );
			if ( ! $src_menu ) {
				pllx_info( "would-skip menu {$item['id']} (source menu no longer exists)" );
				continue;
			}
			$has_menu = ( ! empty( $item['target_id'] ) && wp_get_nav_menu_object( (int) $item['target_id'] ) )
				|| wp_get_nav_menu_object( $src_menu->name . ' (' . strtoupper( $target ) . ')' );
			$verb = $has_menu ? 'update' : 'create';
			$what = ( $has_menu ? 'existing translated menu rebuilt' : 'new translated menu' ) . ' for menu ' . $item['id'] . ' (items rebuilt; also rewrites _menu_item_url)';
		} else {
			// Mirror the write path's existence checks (read-only): a target_id whose object was
			// deleted since the manifest was built is created again, not updated.
			if ( 'term' === $kind && ( ! isset( $item['fields']['name'] ) || '' === $item['fields']['name'] ) ) {
				pllx_info( "would-skip term {$item['source_id']} (empty translated name)" );
				continue;
			}
			if ( 'post' === $kind ) {
				$verb = ( ! empty( $item['target_id'] ) && get_post( $item['target_id'] ) ) ? 'update' : 'create';
			} elseif ( 'term' === $kind ) {
				$verb = ( ! empty( $item['target_id'] ) && get_term( $item['target_id'], $item['taxonomy'] ) instanceof WP_Term ) ? 'update' : 'create';
			} else {
				$verb = empty( $item['target_id'] ) ? 'create' : 'update';
			}
			$what = $kind . ' ' . (int) $item['source_id'] . ( 'update' === $verb ? ' -> ' . (int) $item['target_id'] : '' ) . " ($target)";
		}
		$plan[ 'create' === $verb ? 'create' : 'update' ]++;
		pllx_info( "would-$verb $what" );
	}
	pllx_info( 'would-update internal links, ACF references and custom menu item URLs in the ' . $target . ' content' );
	pllx_info( sprintf( 'plan: %d create, %d update; nothing was written (dry-run).', $plan['create'], $plan['update'] ) );
	return;
}

// ── Write ───────────────────────────────────────────────────────────────────
$written        = 0;
$written_posts   = 0;
$written_attach  = 0;
$written_terms   = 0;
$written_strings = 0;

// source_id => target_id, for posts written this run. Used by the parent-fixup
// pass below. Export order is not parent-first, so a parent's counterpart may
// not exist yet when its child is written -- this map lets the fixup pass run
// after every post has its counterpart.
$post_counterparts = array();
// Post hashes are held here and written only after the parent fixup, so an
// unresolved parent leaves the child dirty for the next run.
$post_hashes       = array();
$parents_unresolved = array();
// Terms get the same treatment, for the insert side of it: wp_insert_term() is
// given no parent, so a translated tree lands flat until a later pass maps each
// parent to its counterpart.
$term_counterparts  = array();
$term_hashes        = array();
$term_parents_unresolved = array();
$acf_copied = 0;
// source_id => target_id of WooCommerce products created this run: they get their shared
// data (price, SKU, stock, categories) in the product pass below, after the terms exist.
$new_products = array();
// Same for the other new posts: their terms are mapped once every term has its counterpart.
$new_posts = array();

foreach ( $manifest['items'] as $item ) {
	if ( 'post' === $item['kind'] ) {
		$source_id   = (int) $item['source_id'];
		$source_post = get_post( $source_id );
		$fields      = $item['fields'];
		$is_attachment = 'attachment' === $source_post->post_type;

		if ( $is_attachment ) {
			$existing_target_id = ( ! empty( $item['target_id'] ) && get_post( $item['target_id'] ) )
				? (int) $item['target_id']
				: 0;

			if ( $existing_target_id ) {
				// The counterpart already exists (a prior run created it via
				// create_media_translation()); only the translated text needs
				// updating, so a plain wp_update_post() is enough here.
				$target_id = $existing_target_id;
			} else {
				// Attachments need Polylang's own duplication path, not
				// wp_insert_post: create_media_translation() copies the
				// attachment metadata and _wp_attached_file, without which the
				// counterpart is broken media pointing at no file. It also
				// sets the language and joins the translation group itself, so
				// those two steps below are skipped for this branch.
				$target_id = PLL()->model->post->create_media_translation( $source_id, $target );

				if ( empty( $target_id ) ) {
					pllx_warn( "attachment $source_id: create_media_translation() failed" );
					continue;
				}
			}

			$update = array( 'ID' => $target_id );
			if ( isset( $fields['post_title'] ) ) {
				$update['post_title'] = $fields['post_title'];
			}
			if ( isset( $fields['post_content'] ) ) {
				$update['post_content'] = $fields['post_content'];
			}
			if ( isset( $fields['post_excerpt'] ) ) {
				$update['post_excerpt'] = $fields['post_excerpt'];
			}
			// wp_slash() is required, not cosmetic: wp_insert_post(),
			// wp_update_post(), wp_insert_term(), wp_update_term() and
			// wp_update_nav_menu_item() all wp_unslash() their payload before
			// it reaches the database (core post.php:4981,
			// taxonomy.php:2510/3301, nav-menu.php:514/531). Handing them a
			// raw string therefore strips ONE level of backslashes from real
			// content on every single write, and it compounds once per
			// export/import cycle: "C:\\Users\\test" becomes "C:Userstest".
			// Every writer below is slashed for this reason.
			$res = wp_update_post( wp_slash( $update ), true );
			if ( is_wp_error( $res ) ) {
				pllx_warn( "attachment $source_id -> $target_id: " . $res->get_error_message() );
				continue;
			}

			$post_counterparts[ $source_id ] = $target_id;
			$post_hashes[ $source_id ]       = $item['hash'];
			$written++;
			$written_attach++;
			pllx_info( "  attachment $source_id -> $target_id" );
			continue;
		}

		$postarr = array(
			'post_title'   => isset( $fields['post_title'] ) ? $fields['post_title'] : $source_post->post_title,
			'post_content' => isset( $fields['post_content'] ) ? $fields['post_content'] : '',
			'post_excerpt' => isset( $fields['post_excerpt'] ) ? $fields['post_excerpt'] : '',
			'post_name'    => isset( $fields['post_name'] ) ? sanitize_title( $fields['post_name'] ) : '',
			'post_type'    => $source_post->post_type,
			'post_status'  => $source_post->post_status,
			'post_parent'  => 0,
			'menu_order'   => $source_post->menu_order,
		);

		$is_new_post = ! ( ! empty( $item['target_id'] ) && get_post( $item['target_id'] ) );
		if ( ! $is_new_post ) {
			$postarr['ID'] = (int) $item['target_id'];
			$target_id     = wp_update_post( wp_slash( $postarr ), true );
		} else {
			// A new counterpart takes its source's author. Left out, wp_insert_post()
			// falls back to get_current_user_id(), which is 0 under wp eval-file, and
			// /wp-finalize Check 7 fails every translated page. An existing
			// counterpart keeps whatever author an editor gave it.
			// Its dates too: left out, every translation carries its creation moment, so
			// listings order differently per language and show another date.
			$postarr                = pllx_counterpart_dates( $postarr, $source_post );
			$postarr['post_author'] = (int) $source_post->post_author;
			$target_id              = wp_insert_post( wp_slash( $postarr ), true );
		}

		if ( is_wp_error( $target_id ) ) {
			pllx_warn( "post $source_id: " . $target_id->get_error_message() );
			continue;
		}

		// Language first, then the complete group. pll_save_post_translations()
		// REPLACES the whole group -- it is not a merge -- so any language not
		// named in the array is silently dropped from the group even if that
		// language's post still exists. Read the existing group first and
		// merge into it rather than building a fresh two-key array.
		pll_set_post_language( $target_id, $target );
		$post_group = pll_get_post_translations( $source_id );
		$post_group[ $source ] = $source_id;
		$post_group[ $target ] = $target_id;
		pll_save_post_translations( $post_group );

		// Non-text fields are copied verbatim; only text was translated.
		$thumb = get_post_thumbnail_id( $source_id );
		if ( $thumb ) {
			set_post_thumbnail( $target_id, $thumb );
		}

		if ( function_exists( 'update_field' ) ) {
			// Before the translated values: containers arrive whole, then the
			// manifest overwrites the text keys inside them.
			$acf_copied += pllx_acf_copy_untranslated( $source_id, $target_id );
		}

		if ( ! empty( $item['acf'] ) && function_exists( 'update_field' ) ) {
			foreach ( $item['acf'] as $dotted => $value ) {
				pllx_acf_write( $target_id, $dotted, $value, $source_id );
			}
		} elseif ( ! empty( $item['acf'] ) ) {
			// #9: no silent skip. Export ran with a fields plugin active and
			// import did not, so these strings would be dropped -- and the
			// hash recorded anyway, making them unreachable on every later run.
			pllx_fail( "item {$item['id']} carries ACF values but no custom-fields plugin is active; activate ACF or SCF and re-run." );
		}

		$post_counterparts[ $source_id ] = $target_id;
		if ( $is_new_post ) {
			pllx_copy_sticky( $source_id, $target_id );
			if ( 'product' === $source_post->post_type ) {
				$new_products[ $source_id ] = (int) $target_id;
			} else {
				// Terms wait for the term items of this run (they may come later in the
				// manifest); products get theirs from the store bridge below.
				$new_posts[ $source_id ] = (int) $target_id;
			}
		}
		$post_hashes[ $source_id ]       = $item['hash'];
		$written++;
		$written_posts++;
		pllx_info( "  post $source_id -> $target_id" );

	} elseif ( 'term' === $item['kind'] ) {
		$source_id = (int) $item['source_id'];
		$taxonomy  = $item['taxonomy'];
		$fields    = $item['fields'];
		$name      = isset( $fields['name'] ) ? $fields['name'] : '';
		$slug      = isset( $fields['slug'] ) ? sanitize_title( $fields['slug'] ) : '';

		if ( '' === $name ) {
			pllx_warn( "term $source_id has an empty name; skipping" );
			continue;
		}

		// instanceof, not ! is_wp_error(): get_term() returns NULL for an id that
		// does not exist, so the old test was TRUE for a dangling target_id and
		// took the update branch, where wp_update_term() fails with
		// invalid_term_id and the term is skipped for good. This is the same
		// trap already documented in the validation loop above -- the post
		// branch gets it right by using get_post(), which falls through to
		// insert. A dangling id reaches here whenever Polylang's group still
		// names a term that was removed without its hooks running.
		if ( ! empty( $item['target_id'] ) && get_term( $item['target_id'], $taxonomy ) instanceof WP_Term ) {
			$target_id = (int) $item['target_id'];
			$res       = wp_update_term( $target_id, $taxonomy, wp_slash( array(
				'name'        => $name,
				'slug'        => $slug,
				'description' => isset( $fields['description'] ) ? $fields['description'] : '',
			) ) );
		} else {
			// $name is a positional argument, so it needs its own wp_slash();
			// wp_insert_term() unslashes it out of $args just the same.
			$res = wp_insert_term( wp_slash( $name ), $taxonomy, wp_slash( array(
				'slug'        => $slug,
				'description' => isset( $fields['description'] ) ? $fields['description'] : '',
			) ) );
		}

		if ( is_wp_error( $res ) ) {
			// A term already carrying this name/slug but sitting outside the
			// translation group is the single most likely way an insert fails
			// here, and it never healed itself: every re-run repeated the same
			// warning while verify kept failing. Polylang's language suffix
			// cannot rescue it either, because pll_set_term_language() runs
			// after the insert and PLL_Term_Slug needs a filter that nothing
			// supplies under wp eval-file. The id needed to fix it is already
			// in the error data, so adopt that term and let the group merge
			// below claim it.
			$existing = 'term_exists' === $res->get_error_code() ? (int) $res->get_error_data() : 0;
			if ( ! $existing ) {
				pllx_warn( "term $source_id: " . $res->get_error_message() );
				continue;
			}
			pllx_info( "  term $source_id: adopting existing term $existing ($taxonomy)" );
			$target_id = $existing;
		} else {
			$target_id = (int) $res['term_id'];
		}

		// Merge into the existing group -- see the equivalent comment in the
		// post branch above. pll_save_term_translations() also replaces rather
		// than merges.
		pll_set_term_language( $target_id, $target );
		$term_group = pll_get_term_translations( $source_id );
		$term_group[ $source ] = $source_id;
		$term_group[ $target ] = $target_id;
		pll_save_term_translations( $term_group );

		// A term's own custom fields -- a repeater of checklist rows attached
		// to a taxonomy term is the shape that surfaced this -- are not post
		// meta and post_translations does nothing for them. Same two-step as
		// the post branch: copy what was never sent for translation first
		// (images, numbers, toggles, references), then write the translated
		// values from the manifest over it.
		if ( function_exists( 'update_field' ) ) {
			$acf_copied += pllx_acf_copy_untranslated_term( $source_id, $target_id, $taxonomy );
		}

		if ( ! empty( $item['acf'] ) && function_exists( 'update_field' ) ) {
			$term_context = $taxonomy . '_' . $target_id;
			$source_context = $taxonomy . '_' . $source_id;
			foreach ( $item['acf'] as $dotted => $value ) {
				pllx_acf_write( $term_context, $dotted, $value, $source_context );
			}
		} elseif ( ! empty( $item['acf'] ) ) {
			pllx_fail( "item {$item['id']} carries ACF values but no custom-fields plugin is active; activate ACF or SCF and re-run." );
		}

		$term_counterparts[ $source_id ] = array( $target_id, $taxonomy );
		$term_hashes[ $source_id ]       = $item['hash'];
		$written++;
		$written_terms++;
		pllx_info( "  term $source_id -> $target_id ($taxonomy)" );

	} elseif ( 'string' === $item['kind'] ) {
		$value = isset( $item['fields']['value'] ) ? $item['fields']['value'] : '';
		if ( '' === $value ) {
			pllx_warn( "item {$item['id']} has an empty translated value; skipping" );
			continue;
		}
		pllx_string_translate( $item['id'], $value, $target );
		$written++;
		$written_strings++;

	} elseif ( 'menu' === $item['kind'] ) {
		$location   = $item['location'];
		$source_menu = wp_get_nav_menu_object( (int) $item['menu_id'] );
		if ( ! $source_menu ) {
			pllx_warn( "menu {$item['menu_id']} no longer exists; skipping" );
			continue;
		}

		$target_menu_name = $source_menu->name . ' (' . strtoupper( $target ) . ')';

		if ( ! empty( $item['target_id'] ) && wp_get_nav_menu_object( (int) $item['target_id'] ) ) {
			$target_menu_id = (int) $item['target_id'];
		} else {
			$existing = wp_get_nav_menu_object( $target_menu_name );
			if ( $existing ) {
				$target_menu_id = (int) $existing->term_id;
			} else {
				$created = wp_create_nav_menu( $target_menu_name );
				if ( is_wp_error( $created ) ) {
					pllx_warn( "menu: " . $created->get_error_message() );
					continue;
				}
				$target_menu_id = (int) $created;
			}
		}

		// A manifest naming the SOURCE menu as its own target would make the
		// rebuild below hard-delete every item out of a real menu and then
		// find nothing to copy back. Unrecoverable, and the validation loop
		// never looks at menu ids, so it is refused here.
		if ( $target_menu_id === (int) $item['menu_id'] ) {
			pllx_fail( "item {$item['id']} names menu {$item['menu_id']} as both source and target; refusing to empty a real menu." );
		}

		// Read BEFORE the delete loop. When these two were the other way
		// round, any path that made target and source the same menu emptied it
		// and then read zero items back.
		//
		// Reconciliation counters: every source item must land as either
		// written or skipped-with-a-reason. A translated menu silently missing
		// most of its entries is a worse outcome for a visitor than one
		// mis-pointed item, and nothing else would ever catch it -- so this is
		// asserted by the caller, not just logged.
		$source_items    = (array) wp_get_nav_menu_items( (int) $item['menu_id'] );

		// Rebuild from scratch so a re-run cannot accumulate duplicates.
		foreach ( (array) wp_get_nav_menu_items( $target_menu_id ) as $old ) {
			wp_delete_post( $old->ID, true );
		}

		$menu_source_ct  = count( $source_items );
		$menu_written_ct = 0;
		$menu_skipped_ct = 0;
		$skip_reasons    = array();

		$id_map  = array();
		// old_id => [ 'parent' => old_parent_id, 'new_id' => new_id|null ].
		// Parent links are corrected in a second pass below, once every
		// surviving item in this menu exists -- menu order is not
		// parent-first, the same reasoning as the post parent-fixup pass
		// further down this file.
		$records = array();

		foreach ( $source_items as $mi ) {
			$title = isset( $item['fields'][ 'item_' . $mi->ID ] )
				? $item['fields'][ 'item_' . $mi->ID ]
				: $mi->title;

			$args = array(
				'menu-item-title'     => $title,
				'menu-item-status'    => 'publish',
				'menu-item-type'      => $mi->type,
				'menu-item-parent-id' => 0, // corrected in the parent-fixup pass below.
				'menu-item-position'  => (int) $mi->menu_order,
			);

			$skip_reason = null;

			if ( 'post_type' === $mi->type ) {
				// The whole point: re-point at the target-language object.
				$translations = pll_get_post_translations( (int) $mi->object_id );
				if ( empty( $translations[ $target ] ) ) {
					$skip_reason = "no $target counterpart";
				} else {
					$args['menu-item-object']    = $mi->object;
					$args['menu-item-object-id'] = (int) $translations[ $target ];
				}
			} elseif ( 'taxonomy' === $mi->type ) {
				$translations = pll_get_term_translations( (int) $mi->object_id );
				if ( empty( $translations[ $target ] ) ) {
					$skip_reason = "no $target term counterpart";
				} else {
					$args['menu-item-object']    = $mi->object;
					$args['menu-item-object-id'] = (int) $translations[ $target ];
				}
			} elseif ( 'custom' === $mi->type ) {
				$args['menu-item-url'] = $mi->url;
			} elseif ( 'post_type_archive' === $mi->type ) {
				// Keyed by a post type slug, not an object id, so there is no
				// per-language counterpart to look up -- and none is needed.
				// wp_setup_nav_menu_item() resolves an archive item's URL at
				// RENDER time through get_post_type_archive_link(), and
				// Polylang localizes that against the current language.
				// Measured on Polylang 3.8.7 with force_lang=1: the same call
				// returns /tienda/ with curlang=es and /en/tienda/ with
				// curlang=en. So this item is COPIED, not re-pointed:
				// menu-item-object carries the post type slug and
				// menu-item-url is deliberately left unset, since writing
				// $mi->url would freeze the SOURCE permalink into the
				// translated menu. Skipping it, which an earlier version did,
				// silently deletes a working nav entry from every translated
				// menu.
				$args['menu-item-object'] = $mi->object;
			} else {
				$skip_reason = "unhandled menu item type '{$mi->type}'";
			}

			if ( null !== $skip_reason ) {
				pllx_warn( "  menu item '{$mi->title}' has $skip_reason; skipping" );
				$menu_skipped_ct++;
				$skip_reasons[ $skip_reason ] = isset( $skip_reasons[ $skip_reason ] ) ? $skip_reasons[ $skip_reason ] + 1 : 1;
				$records[ (int) $mi->ID ] = array( 'parent' => (int) $mi->menu_item_parent, 'new_id' => null );
				continue;
			}

			$new_id = wp_update_nav_menu_item( $target_menu_id, 0, wp_slash( $args ) );
			if ( is_wp_error( $new_id ) ) {
				pllx_warn( "  menu item '{$mi->title}': " . $new_id->get_error_message() );
				$menu_skipped_ct++;
				$skip_reasons['write error'] = isset( $skip_reasons['write error'] ) ? $skip_reasons['write error'] + 1 : 1;
				$records[ (int) $mi->ID ] = array( 'parent' => (int) $mi->menu_item_parent, 'new_id' => null );
				continue;
			}

			$id_map[ (int) $mi->ID ]  = (int) $new_id;
			$records[ (int) $mi->ID ] = array( 'parent' => (int) $mi->menu_item_parent, 'new_id' => (int) $new_id );
			$menu_written_ct++;
		}

		// Parent fixup: menu order is not parent-first, so a child item can be
		// built before its parent, in which case it would otherwise be left
		// under 'menu-item-parent-id' => 0 and the submenu would flatten.
		// Fixed the same way as the post parent-fixup pass below: correct
		// every surviving item's parent now that all of them exist.
		foreach ( $records as $rec ) {
			if ( null === $rec['new_id'] || 0 === $rec['parent'] ) {
				continue;
			}
			if ( empty( $id_map[ $rec['parent'] ] ) ) {
				continue; // Parent itself was skipped; leave at top level rather than guess.
			}
			update_post_meta( $rec['new_id'], '_menu_item_menu_item_parent', (string) $id_map[ $rec['parent'] ] );
		}

		// Per-language assignment lives in the polylang option, not theme mods.
		$theme_slug = get_stylesheet();
		$options    = get_option( 'polylang' );
		if ( ! isset( $options['nav_menus'] ) || ! is_array( $options['nav_menus'] ) ) {
			$options['nav_menus'] = array();
		}
		$options['nav_menus'][ $theme_slug ][ $location ][ $source ] = (int) $item['menu_id'];
		$options['nav_menus'][ $theme_slug ][ $location ][ $target ] = $target_menu_id;
		update_option( 'polylang', $options );

		// The option above is a per-language OVERRIDE, not the whole story.
		// Polylang's own frontend filter only substitutes the value of a
		// location it finds ALREADY present in the core 'nav_menu_locations'
		// theme_mod -- it never adds a location that mod does not have. A
		// location assigned only through automation that writes straight to
		// this option (this script; also a seeding step that mirrors it) can
		// leave that mod with no entry at all, in which case Polylang's filter
		// has nothing to override, wp_nav_menu() falls through to its
		// hard-coded fallback markup, and EVERY language renders that
		// fallback -- including the source language, which can look correct
		// by coincidence and hide the defect completely. Guarantee the slot
		// exists, seeded with the source menu when missing, so there is
		// something there for Polylang to override.
		$core_locations = get_theme_mod( 'nav_menu_locations', array() );
		if ( ! is_array( $core_locations ) ) {
			$core_locations = array();
		}
		if ( empty( $core_locations[ $location ] ) ) {
			$core_locations[ $location ] = (int) $item['menu_id'];
			set_theme_mod( 'nav_menu_locations', $core_locations );
			pllx_info( "  location '$location' had no 'nav_menu_locations' theme_mod entry; seeded it with the source menu so Polylang has something to override." );
		}

		update_term_meta( $target_menu_id, PLLX_HASH_META, $item['hash'] );
		$written++;

		$reason_summary = array();
		foreach ( $skip_reasons as $reason => $count ) {
			$reason_summary[] = "$reason: $count";
		}
		pllx_info( "  menu {$item['menu_id']} -> $target_menu_id ($location)" );
		pllx_info( sprintf(
			'  menu %s reconciliation: source=%d written=%d skipped=%d%s',
			$location,
			$menu_source_ct,
			$menu_written_ct,
			$menu_skipped_ct,
			$reason_summary ? ' (' . implode( ', ', $reason_summary ) . ')' : ''
		) );
	}
}

// ── Parent fixup ──────────────────────────────────────────────────────────
//
// Every post above was written with post_parent = 0, since export order is
// not parent-first: a child can appear before its parent in the manifest, so
// there is no way to know the parent's counterpart id while writing the
// child inline. This second pass runs only after every post counterpart in
// this run exists, so it can look each one up.
$parents_fixed = 0;
foreach ( $post_counterparts as $source_id => $target_id ) {
	$source_post = get_post( $source_id );
	if ( ! $source_post || 0 === (int) $source_post->post_parent ) {
		continue;
	}

	$source_parent_id = (int) $source_post->post_parent;
	$parent_translations = pll_get_post_translations( $source_parent_id );

	if ( empty( $parent_translations[ $target ] ) ) {
		// Parent has no counterpart yet (not in this manifest, or not yet
		// translated). Nothing to point at; leave post_parent at 0 rather
		// than guess -- but do NOT record this child's hash, or the next
		// export will consider it current and it will never be revisited.
		$parents_unresolved[ $source_id ] = true;
		continue;
	}

	$target_parent_id = (int) $parent_translations[ $target ];
	$res = wp_update_post( array(
		'ID'          => $target_id,
		'post_parent' => $target_parent_id,
	), true );

	if ( is_wp_error( $res ) ) {
		pllx_warn( "post $target_id: could not set post_parent to $target_parent_id: " . $res->get_error_message() );
		$parents_unresolved[ $source_id ] = true;
		continue;
	}

	$parents_fixed++;
}

// ── Term parent fixup ─────────────────────────────────────────────────────
//
// wp_insert_term() is passed no parent, so a source tree came out as a set of
// root terms. The term payload carries no parent on purpose: export order is
// not parent-first here any more than it is for posts, so the mapping can only
// be done once every counterpart in this run exists.
//
// wp_update_term() does NOT need to be part of that story: measured on core
// 6.x, it array_merge()es the existing term over the defaults BEFORE
// wp_parse_args() fills them, so an update that passes no 'parent' preserves
// the one already stored. An earlier version of this comment claimed the
// opposite.
//
// Ceiling, shared with the post parent fixup above: the mapped parent is
// written on every run, so a translated term an editor deliberately re-parented
// is put back under the source's structure. Translations mirror the source
// tree; there is no per-term ownership record like the ACF reference pass has.
$term_parents_fixed = 0;
foreach ( $term_counterparts as $source_id => $pair ) {
	list( $target_id, $taxonomy ) = $pair;
	$source_term = get_term( $source_id, $taxonomy );
	if ( ! $source_term instanceof WP_Term || 0 === (int) $source_term->parent ) {
		continue;
	}

	$parent_group = pll_get_term_translations( (int) $source_term->parent );
	if ( empty( $parent_group[ $target ] ) ) {
		// Same rule as posts: nothing to point at, so leave it at the root and
		// withhold the hash so the next run retries instead of calling it done.
		$term_parents_unresolved[ $source_id ] = true;
		continue;
	}

	$res = wp_update_term( $target_id, $taxonomy, array( 'parent' => (int) $parent_group[ $target ] ) );
	if ( is_wp_error( $res ) ) {
		pllx_warn( "term $target_id: could not set parent: " . $res->get_error_message() );
		$term_parents_unresolved[ $source_id ] = true;
		continue;
	}
	$term_parents_fixed++;
}

foreach ( $term_hashes as $source_id => $hash ) {
	if ( isset( $term_parents_unresolved[ $source_id ] ) ) {
		continue;
	}
	update_term_meta( $term_counterparts[ $source_id ][0], PLLX_HASH_META, $hash );
}

// Now, and only now, are post hashes safe to record. A child written with
// post_parent = 0 whose parent turned out to have no counterpart -- because
// the parent's own write failed earlier in this run, or it simply is not
// translated yet -- is deliberately left without a hash, so the next export
// picks it up again and the fixup gets another chance. Recording it inline,
// as this used to, made that child permanently invisible: its hash matched,
// so it never re-entered a manifest, so the fixup never saw it again, and it
// sat at the site root with a changed permalink that nothing reports.
$hashes_withheld = 0;
foreach ( $post_hashes as $source_id => $hash ) {
	if ( isset( $parents_unresolved[ $source_id ] ) ) {
		$hashes_withheld++;
		continue;
	}
	update_post_meta( $post_counterparts[ $source_id ], PLLX_HASH_META, $hash );
}
if ( $hashes_withheld ) {
	pllx_warn( sprintf(
		'%d post(s) left unhashed because their parent has no %s counterpart yet; re-run after translating the parent.',
		$hashes_withheld,
		$target
	) );
}

// ── Terms of new counterparts ───────────────────────────────────────────────
//
// A new counterpart takes the translated counterparts of its source's terms
// (the same term for an untranslated taxonomy). It runs after every term item of
// this run has been written, so a term translated in the same manifest is found.
// An existing translation keeps the terms an editor gave it.
$terms_missing = 0;
foreach ( $new_posts as $source_id => $target_id ) {
	$terms_missing += pllx_copy_post_terms( $source_id, $target_id, $target );
}
if ( $terms_missing ) {
	pllx_warn( sprintf( '%d term(s) of the new translations have no %s counterpart yet and were left off; translate them, then edit those posts.', $terms_missing, $target ) );
}

// ── WooCommerce products ────────────────────────────────────────────────────
//
// A product is a post plus WooCommerce data that is not text: price, SKU, stock, type,
// sizes, attributes, gallery. wp_insert_post() above created the translation with none of
// it, which is a product with no price. The store-polylang bridge copies it, and maps the
// categories and tags to their counterparts, which exist only after the term passes above.
// Existing translations are not touched: the bridge keeps their shared data in sync.
$products_copied = 0;
foreach ( $new_products as $source_id => $target_id ) {
	if ( ! function_exists( 'store_pll_copy_product' ) ) {
		pllx_warn( "product $target_id has no price, SKU or stock: delete this translation, activate the store-polylang plugin (/wp-woo-setup installs it on a Polylang site), and translate the product again." );
		continue;
	}
	$res = store_pll_copy_product( $source_id, $target_id, $target );
	if ( empty( $res['copied'] ) ) {
		pllx_warn( "product $target_id: its shared data could not be copied from product $source_id." );
		continue;
	}
	if ( $res['terms_missing'] ) {
		pllx_warn( sprintf( 'product %d: %d categor(ies)/tag(s) have no %s counterpart yet and were left off; translate them, then edit the product.', $target_id, $res['terms_missing'], $target ) );
	}
	$products_copied++;
}

// ── Internal link rewrite pass ──────────────────────────────────────────────
//
// A source post's content, or an ACF reference field, may point at another
// source-language post by its own permalink or id. The main loop above
// copies post_content (and reference-holding ACF field types are not part of
// the translatable payload at all -- see pllx_acf_payload()'s docblock), so
// that reference still points at the SOURCE-language post after import: a
// visitor on the English page clicks a button and lands back on the Spanish
// site. This is the same defect pll-verify.php's menu check exists to catch,
// in a different store.
//
// Scope: every TARGET-language post with a SOURCE-language counterpart, not
// only the ones (re)written by the loop above. A link's target may gain its
// own counterpart only in THIS run, on a post that hashed as unchanged and
// was therefore skipped by the main loop -- restricting this pass to
// $post_counterparts would leave that link pointing at the source language
// forever, since the linking post's hash never changes again to bring it
// back through the main loop. The pass is idempotent (each rewrite is
// compared against the current value before writing, so a second run finds
// nothing left to change) and cheap, so it runs over every post every time.
$links_rewritten    = 0;
$acf_refs_rewritten = 0;

$translated_types = array_keys( PLL()->model->get_translated_post_types() );
$candidate_ids     = get_posts( array(
	'post_type'        => $translated_types,
	'post_status'      => array( 'publish', 'draft', 'pending', 'private', 'inherit' ),
	'numberposts'      => -1,
	'fields'           => 'ids',
	'suppress_filters' => false,
) );

$has_acf = function_exists( 'get_field_objects' ) && function_exists( 'update_field' );

foreach ( $candidate_ids as $target_post_id ) {
	if ( pll_get_post_language( $target_post_id ) !== $target ) {
		continue;
	}
	$group = pll_get_post_translations( $target_post_id );
	if ( empty( $group[ $source ] ) ) {
		continue; // no source counterpart -- nothing to have inherited a stale link from.
	}
	$source_post_id = (int) $group[ $source ];

	$post = get_post( $target_post_id );
	if ( ! $post || false === strpos( (string) $post->post_content, 'href=' ) ) {
		// No href at all -- cheap skip before the regex, not a correctness
		// requirement (preg_replace_callback would simply find nothing).
	} else {
		$content     = $post->post_content;
		$new_content = preg_replace_callback(
			'/href=(["\'])([^"\']+)\1/',
			function ( $m ) use ( $target, $target_post_id ) {
				return 'href=' . $m[1] . pllx_repoint_internal_url( $m[2], $target, "post $target_post_id" ) . $m[1];
			},
			$content
		);

		if ( $new_content !== $content ) {
			$res = wp_update_post( wp_slash( array( 'ID' => $target_post_id, 'post_content' => $new_content ) ), true );
			if ( is_wp_error( $res ) ) {
				pllx_warn( "post $target_post_id: could not rewrite internal link(s): " . $res->get_error_message() );
			} else {
				$links_rewritten++;
			}
		}
	}

	if ( $has_acf ) {
		$acf_refs_rewritten += pllx_repoint_acf_refs( $source_post_id, $target_post_id, $target );
	}
}

pllx_info( sprintf(
	'Rewrote internal link(s) in %d post(s) and %d ACF reference field(s).',
	$links_rewritten,
	$acf_refs_rewritten
) );

// ── Custom menu items pointing at a post (ruling T9-F) ──────────────────────
//
// The menu branch above copies a 'custom' item's URL verbatim, on the theory
// that a custom item is an arbitrary external URL -- but that is false
// whenever the URL happens to be one of the site's own permalinks: a
// duplicated menu produces exactly this shape (a literal href, not an
// object id + type Polylang can re-point through pll_get_post_translations),
// so a stale source-language slug here is the same defect this whole task
// exists to close, in a different store. pll-verify.php's check 1 only ever
// inspected 'post_type' and 'taxonomy' items, so it could not see this at
// all. Scope: every TARGET-language menu recorded in the 'polylang' option,
// run every time, for the same reason as the pass above.
$custom_menu_items_rewritten = 0;
$theme_slug                  = get_stylesheet();
$polylang_options            = get_option( 'polylang' );
$nav_menu_locations          = isset( $polylang_options['nav_menus'][ $theme_slug ] ) ? $polylang_options['nav_menus'][ $theme_slug ] : array();

foreach ( $nav_menu_locations as $per_lang ) {
	if ( empty( $per_lang[ $target ] ) ) {
		continue;
	}
	foreach ( (array) wp_get_nav_menu_items( (int) $per_lang[ $target ] ) as $mi ) {
		if ( 'custom' !== $mi->type ) {
			continue;
		}
		$new_url = pllx_repoint_internal_url( $mi->url, $target, "menu item {$mi->ID}" );
		if ( $new_url !== $mi->url ) {
			update_post_meta( (int) $mi->ID, '_menu_item_url', $new_url );
			$custom_menu_items_rewritten++;
		}
	}
}

pllx_info( sprintf( 'Rewrote %d custom menu item URL(s).', $custom_menu_items_rewritten ) );

pllx_info( sprintf(
	'Wrote %d item(s): %d post(s), %d attachment(s), %d term(s), %d string(s).',
	$written,
	$written_posts,
	$written_attach,
	$written_terms,
	$written_strings
) );
pllx_info( sprintf( 'Fixed %d parent-child relationship(s).', $parents_fixed ) );
pllx_info( sprintf( 'Fixed %d term parent relationship(s).', $term_parents_fixed ) );
pllx_info( sprintf( 'Copied %d untranslated ACF value(s) to new counterparts.', $acf_copied ) );
if ( $new_products ) {
	pllx_info( sprintf( 'Gave %d new product translation(s) their price, SKU, stock and categories.', $products_copied ) );
}

// pllx_acf_write() and its resolver (pllx_acf_set(), pllx_acf_descend(),
// pllx_acf_layout_subs()) all live in pll-lib.php. The resolver is pure and is
// executed by tests/checks/wp-polylang-nesting.sh under bare PHP; pllx_acf_write()
// itself calls get_field()/update_field() and is executed by
// tests/checks/wp-polylang-integration.sh inside a real WordPress fixture. Neither
// could reach them here: this file runs a whole import at top level, so it cannot
// be required, and a function only reachable by running an import is a function
// nothing tests.






/**
 * Copy every ACF value the pipeline does NOT translate from source to target.
 *
 * pllx_acf_walk() only emits text/textarea/wysiwyg, so images, numbers,
 * booleans, selects, dates and plain urls never reached a new counterpart at
 * all: a freshly created translation came out with its text filled in and
 * everything else blank. pll-lib.php claimed these were "copied verbatim by
 * the importer" -- nothing did the copying.
 *
 * Only fields the target has never had set are copied, so this cannot undo an
 * editorial change, and re-runs write nothing. Reference types are skipped
 * because pllx_repoint_acf_refs() owns them: they need MAPPING to the target
 * language, not a verbatim copy that would point the translation at
 * source-language content.
 *
 * Containers (group, repeater, flexible_content) are copied whole and then
 * overwritten key by key by the manifest's translated values, which also
 * means a first-write row arrives with its structure and its acf_fc_layout
 * tag already intact.
 *
 * Ceiling: an image or file id is copied as-is rather than swapped for its
 * media translation. That matches the documented contract and what the live
 * fixture asserts; mapping media would be a separate decision.
 *
 * Returns the number of fields copied.
 */
function pllx_acf_copy_untranslated( $source_id, $target_id ) {
	$source_objects = get_field_objects( $source_id );
	if ( ! is_array( $source_objects ) ) {
		return 0;
	}

	$translated = array( 'text', 'textarea', 'wysiwyg' );
	$references = array( 'link', 'page_link', 'post_object', 'relationship' );
	$containers = array( 'group', 'repeater', 'flexible_content' );
	$copied     = 0;

	foreach ( $source_objects as $name => $obj ) {
		$type = isset( $obj['type'] ) ? $obj['type'] : '';
		if ( in_array( $type, $translated, true ) || in_array( $type, $references, true ) ) {
			continue;
		}
		// 'clone' is skipped for the same reason pllx_acf_walk() has no branch
		// for it: with group display it is a second object over the SAME
		// underlying meta, so copying it would write the same values twice.
		if ( 'clone' === $type ) {
			continue;
		}
		// metadata_exists(), not an empty() test: false and 0 are legitimate
		// values for true_false and number, and an empty() check would keep
		// overwriting them on every run.
		if ( metadata_exists( 'post', $target_id, $name ) ) {
			continue;
		}

		// Raw meta, NOT update_field( $name, $obj['value'] ). get_field_objects()
		// returns FORMATTED values, and handing a formatted value back to
		// update_field() is not a round trip: measured on an image field with
		// return_format 'array', update_field() stores '0' and the image is
		// gone. ACF's own default for that field type is 'array', so the
		// formatted path loses media on most real sites -- it only looked
		// correct here because the fixture happens to use return_format 'id'.
		//
		// Copying the stored rows verbatim is also what "copied verbatim"
		// actually means, and it is format-agnostic: whatever ACF wrote is
		// what the counterpart gets, including the `_name` => field-key
		// companion row ACF needs to resolve the field at read time.
		$keys = array( $name, '_' . $name );
		if ( in_array( $type, $containers, true ) ) {
			// Containers store one row per sub-value:
			// `repeater` => count, `repeater_0_sub` => value, plus each
			// `_repeater_0_sub` => field key. The prefix carries the trailing
			// underscore so a sibling field sharing a name stem is not caught.
			foreach ( pllx_meta_keys_with_prefix( $source_id, $name . '_' ) as $k ) {
				$keys[] = $k;
			}
		}

		$wrote = false;
		foreach ( array_unique( $keys ) as $key ) {
			if ( ! metadata_exists( 'post', $source_id, $key ) ) {
				continue;
			}
			$raw = get_post_meta( $source_id, $key, true );
			update_post_meta( $target_id, $key, wp_slash( $raw ) );
			$wrote = true;
		}
		if ( $wrote ) {
			$copied++;
		}
	}

	return $copied;
}

/**
 * Every meta key on a post that starts with $prefix, plus its `_`-prefixed
 * companion. Used to find a container field's stored sub-rows.
 */
function pllx_meta_keys_with_prefix( $post_id, $prefix ) {
	$found = array();
	foreach ( array_keys( (array) get_post_meta( $post_id ) ) as $key ) {
		$bare = ( '_' === substr( $key, 0, 1 ) ) ? substr( $key, 1 ) : $key;
		if ( 0 === strpos( $bare, $prefix ) ) {
			$found[] = $key;
		}
	}
	return $found;
}

/**
 * Term-meta counterpart of pllx_acf_copy_untranslated() above -- same
 * reasoning, same field-type split, different storage. get_field_objects()
 * takes the same "<taxonomy>_<term_id>" context string used everywhere else
 * in this file for a term, but the raw values it copies verbatim live in
 * wp_termmeta, read and written through get_term_meta()/update_term_meta()
 * instead of the post-meta equivalents.
 *
 * Without this, a translated term came out with only its name, slug and
 * description -- every image, number, toggle and repeater row stayed blank,
 * because pllx_acf_walk() only ever emitted text-bearing types and nothing
 * copied the rest onto a term the way it already did onto a post.
 *
 * Returns the number of fields copied.
 */
function pllx_acf_copy_untranslated_term( $source_id, $target_id, $taxonomy ) {
	$source_objects = get_field_objects( $taxonomy . '_' . $source_id );
	if ( ! is_array( $source_objects ) ) {
		return 0;
	}

	$translated = array( 'text', 'textarea', 'wysiwyg' );
	$references = array( 'link', 'page_link', 'post_object', 'relationship' );
	$containers = array( 'group', 'repeater', 'flexible_content' );
	$copied     = 0;

	foreach ( $source_objects as $name => $obj ) {
		$type = isset( $obj['type'] ) ? $obj['type'] : '';
		if ( in_array( $type, $translated, true ) || in_array( $type, $references, true ) ) {
			continue;
		}
		if ( 'clone' === $type ) {
			continue;
		}
		if ( metadata_exists( 'term', $target_id, $name ) ) {
			continue;
		}

		$keys = array( $name, '_' . $name );
		if ( in_array( $type, $containers, true ) ) {
			foreach ( pllx_meta_keys_with_prefix_term( $source_id, $name . '_' ) as $k ) {
				$keys[] = $k;
			}
		}

		$wrote = false;
		foreach ( array_unique( $keys ) as $key ) {
			if ( ! metadata_exists( 'term', $source_id, $key ) ) {
				continue;
			}
			$raw = get_term_meta( $source_id, $key, true );
			update_term_meta( $target_id, $key, wp_slash( $raw ) );
			$wrote = true;
		}
		if ( $wrote ) {
			$copied++;
		}
	}

	return $copied;
}

/**
 * Every meta key on a term that starts with $prefix, plus its `_`-prefixed
 * companion. Term-meta counterpart of pllx_meta_keys_with_prefix() above.
 */
function pllx_meta_keys_with_prefix_term( $term_id, $prefix ) {
	$found = array();
	foreach ( array_keys( (array) get_term_meta( $term_id ) ) as $key ) {
		$bare = ( '_' === substr( $key, 0, 1 ) ) ? substr( $key, 1 ) : $key;
		if ( 0 === strpos( $bare, $prefix ) ) {
			$found[] = $key;
		}
	}
	return $found;
}




/**
 * Store a string translation in Polylang's own option.
 *
 * Polylang keeps string translations in an MO object per language, saved under
 * a post of type `polylang_mo` whose id comes from PLL_MO::get_id().
 */
/**
 * Ceiling, measured rather than guessed: this re-scans
 * PLL_Admin_Strings::get_strings() and does a full PLL_MO import/export round
 * trip per string, so it is O(n^2) in the number of registered strings. On the
 * test site n is 3 and one scan is under a millisecond, which is why it is
 * left alone. If a theme ever registers hundreds of strings, batch the round
 * trip: load the PLL_MO once, add every translation, save once.
 */
function pllx_string_translate( $item_id, $translated, $target ) {
	if ( ! class_exists( 'PLL_MO' ) ) {
		pllx_warn( 'PLL_MO is unavailable; skipping string translations.' );
		return;
	}

	// Recover the source text: the manifest id ends with md5(source), so match
	// against the registered strings rather than trying to reverse the hash.
	$source_text = null;
	if ( class_exists( 'PLL_Admin_Strings' ) ) {
		foreach ( PLL_Admin_Strings::get_strings() as $entry ) {
			$value   = isset( $entry['string'] ) ? $entry['string'] : '';
			$context = isset( $entry['context'] ) ? $entry['context'] : 'polylang';
			if ( 'string:' . $context . ':' . md5( $value ) === $item_id ) {
				$source_text = $value;
				break;
			}
		}
	}

	if ( null === $source_text ) {
		pllx_warn( "Could not match string item '$item_id' back to a registered string; skipping." );
		return;
	}

	$language = PLL()->model->get_language( $target );
	if ( ! $language ) {
		pllx_warn( "Unknown language '$target' while writing a string; skipping." );
		return;
	}

	$mo = new PLL_MO();
	$mo->import_from_db( $language );
	$mo->add_entry( $mo->make_entry( $source_text, $translated ) );
	$mo->export_to_db( $language );
}
