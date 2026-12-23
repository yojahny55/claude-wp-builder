- **SEC-040 no longer builds the payment gateways to find their settings.** The detection
  snippet read the `woocommerce_*_settings` rows from the database and then also asked
  WooCommerce for its gateway registry. That builds every active gateway, and a gateway's
  constructor can call its provider's API, so a read-only check could send a live request or
  hang on one. The registry added nothing: every name it gave is a row the query already
  returns. The check reports the same findings as before, so its revision stays `SEC-040@2`.
