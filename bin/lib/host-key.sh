# shellcheck shell=bash
# Shared by bin/prod-gate.sh and bin/audit-suite.sh: the one key a server is known by.
# host_key <url-or-host> prints it: scheme, path, query, fragment, userinfo and port are
# dropped, bracketed IPv6 literals keep their brackets, the root dot of `shop.com.` goes,
# and the result is lower-cased. A name with a letter outside ASCII, or a percent-encoded one,
# becomes its punycode form through node, the form a manifest host is read in; without node it
# stays as typed. Both
# scripts must derive the key the same way, or the child of a gated run (which compares
# WP_AUDIT_GATE_HELD to its own key) re-takes the lock its parent holds.
host_key() {
  local h="${1#*://}"
  h="${h%%/*}"; h="${h%%\?*}"; h="${h%%#*}"; h="${h##*@}"
  case "$h" in \[*\]*) h="${h%%]*}]" ;; *) h="${h%%:*}" ;; esac
  case "$h" in \[*) ;; *)
    if [ "$(printf '%s' "$h" | LC_ALL=C tr -d '\000-\044\046-\177')" != "" ]; then
      h="$(node -e 'try { process.stdout.write(new URL("http://" + process.argv[1]).hostname); } catch { process.exit(1); }' "$h" 2>/dev/null || printf '%s' "$h")"
    fi
    while [ "${h%.}" != "$h" ]; do h="${h%.}"; done ;;
  esac
  printf '%s' "$h" | tr '[:upper:]' '[:lower:]'
}
