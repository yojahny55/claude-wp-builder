# Security procedure — vendor request handlers any account can call (SEC-051)

Part of the `wp-audit-standards` skill. Read before SEC-051. The agent's Tier 2 table holds the row; this file holds how to list the handlers, what makes one a finding, its severity and the fix text.

## Contents

- List the handlers
- What is a finding
- Severity
- What it does not see
- Fix text

### Procedure — SEC-051 (vendor code that lets a visitor or a customer act)

Pattern hits in read-only code are not findings: a commercial theme has hundreds, and nobody edits
its files. That rule hid the ones that matter. In one audit, the first pass left out AJAX actions of
a theme's companion plugin that any customer of the store could call to change its settings and
templates. What sets them apart is not the pattern but who can reach the code and what it does, so
this check asks those two questions and no others.

**List the handlers.** Pass every `code_scope.read_only` path of your surface: all of them, or only the
ones your prompt names when the category is split in shards. A shard with no read-only path leaves
SEC-051 out of its report. The command reads the hook table, calls no handler and writes nothing:

```bash
$WP --exec='define("WP_ADMIN",true);define("DOING_AJAX",true);' eval-file ${CLAUDE_PLUGIN_ROOT}/skills/wp-cli-patterns/scripts/list-request-handlers.php <path> <path>
```

Keep both constants. Plugins load their settings screens behind `is_admin()`, which is true for every
`admin-ajax.php` request, a customer's included, and false in WP-CLI. Without the constants those
handlers are missing from the list, and `is_admin()` in the code is never a guard. The JSON starts at
the first line that is only `{`: a noisy plugin can print before it. When the command fails or that
JSON does not parse, SEC-051 is `UNMEASURED` with the error, never a pass.

Each row has `hook`, `access` (`anonymous`: no session needed; `signed-in`: any account, a customer
included) and `callbacks` in the order they run, with `file`. A module that is switched off registers
nothing, so its handlers are not in the list and are not findings.

**What is a finding.** Read the callback of each row, and the functions it calls. It is a `FAIL` when
both are true:

1. **Nothing stops the caller.** No `current_user_can()` (or a REST-style permission function) runs
   before the effect, in the callback or in one that runs earlier on the same hook. A callback with a
   lower priority number from the child theme or a site plugin is often the guard: read it, and when it
   stops the request there is no finding. A nonce is not a permission. It is a guard only when it is
   printed on screens the caller cannot open; one printed on a public page, or on any page of the
   customer's account, protects nobody.
2. **The caller gets something that is not theirs.** It writes a post, term, option, order, file or
   another user's data from an id or value in the request, or it returns data that is not public
   (drafts, orders, customers, settings).

Not findings: a cart, wishlist, comparison, search or filter handler that touches the caller's own
session or returns published content; a handler that checks a capability the caller lacks; a missing
nonce alone, a missing `wp_unslash()`, or any other coding-standard hit. They stay in the
`vendor notes` line.

One finding per callback file. `resource` is the callback's `file` with its line; the evidence names
the hook, the access, the missing check and what the callback writes or returns. Never call the
handler to prove it: reading it is the measurement.

**Severity.**

| What the caller can do | Severity |
|---|---|
| anyone (`anonymous`) writes, or any account changes orders, prices, payments, users, roles, site options or uploads a file, or reads another person's data | CRITICAL |
| an account that is not staff writes anything else (order of entries, a template switched on), or reads unpublished content | WARNING |

When the site lets nobody create an account (`users_can_register` off, and in WooCommerce no account
creation on the account page or at checkout), a `signed-in` handler is one step lower: `WARNING`, then
`INFO`. The code is the same on production, so the clone's severity ceiling does not lower it. What a
clone can get wrong is which modules are on: say `confirm the module is on in production`.

**What it does not see.** Say it in the report's `scope_notes` when it applies:

- a plugin that is not loaded here. For a `Clone-suppressed plugins` entry, which production does
  load, `grep -rnE "wp_ajax_|wc_ajax_|admin_post_|woocommerce_api_"` its folder and read those
  callbacks by hand;
- the payment notification of a gateway (`woocommerce_api_*`). The script does not build the gateways,
  because a constructor can call the payment provider. Find it with the same `grep` in every gateway
  plugin and read it: a notification must verify a signature over the order and the result;
- a handler registered on `admin_init` or later;
- REST routes: SEC-046 reads the MCP, OAuth and agent ones only.

- **Pass:** every row was read and none is a finding, or the list is empty.
- **N/A:** the site is not adopted, or `code_scope.read_only` is empty.
- Message: `<hook> lets <anyone|any signed-in account> <what it does>: no capability check`

**Fix text.** `Fix: manual`, `Owner: manual`. Never edit the vendor file. The method is a guard in the
child theme or the site's own plugin, on the same hook with an earlier priority, that ends the request
unless the account may do it:

```php
add_action( 'wp_ajax_<action>', function () {
	if ( ! current_user_can( 'edit_others_posts' ) ) {
		wp_send_json_error( null, 403 );
	}
}, 1 );
```

Choose the capability of whoever uses that screen, and report the defect to the vendor.
