#!/usr/bin/env bash
# `ssl-generate` always self-signed, so the browser warned on every local site even where the
# user's mkcert CA was already trusted. It now signs with that CA. Pinned here: the CA is the one
# of the user who called sudo, root never opens the user's temporary files, `mkcert -install` is
# never run, and every way mkcert can be unusable ends in openssl. mkcert, sudo, id and openssl
# are stand-ins: nothing here writes outside the temporary directory.
set -euo pipefail
. "$(dirname "$0")/../lib/assert.sh"
require_tool python3
cd "$(dirname "$0")/../.." || exit 1
SCRIPT="${SCRIPT:-bin/wp-env-setup.sh}"
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
mkdir -p "$W/bin" "$W/ca-alice" "$W/ca-root" "$W/tmp"
export LOG="$W/log" ROOTFS="$W/rootfs" W

# sudo -H -u USER CMD runs CMD as that "user"; a root write lands under $ROOTFS; the rest is logged.
cat > "$W/bin/sudo" <<'SH'
#!/usr/bin/env bash
echo "sudo $*" >> "$LOG"
if [ "$1" = -H ] && [ "$2" = -u ]; then AS="$3"; shift 3; AS="$AS" exec "$@"; fi
case "$1" in
  install) [ "$2 $4" = "-m /dev/null" ] || { echo "unexpected install: $*" >> "$LOG"; exit 1; }
           mkdir -p "$ROOTFS$(dirname "$5")"; : > "$ROOTFS$5"; chmod "$3" "$ROOTFS$5" ;;
  tee)     [ -z "${TEE_FAILS:-}" ] || exit 1; cat > "$ROOTFS$2" ;;
esac
SH
cat > "$W/bin/id" <<'SH'
#!/bin/sh
[ "$1" = -u ] && { echo "${FAKE_UID:-1000}"; exit 0; }
exit 1
SH
cat > "$W/bin/mkcert.off" <<'SH'
#!/usr/bin/env bash
echo "mkcert as ${AS:-self}: $*" >> "$LOG"
case "$1" in
  -CAROOT) echo "$W/ca-${AS:-${CA_OF:-alice}}" ;;
  -cert-file) [ -z "${MKCERT_FAILS:-}" ] || { echo partial > "$2"; echo "boom"; exit 1; }
              [ -z "${UNTRUSTED:-}" ] || echo "Note: the local CA is not installed in the system trust store." >&2
              echo "noise on stdout"; echo "cert for $5 by ${AS:-self}" > "$2"; echo "key for $5" > "$4" ;;
esac
SH
printf '#!/bin/sh\nexit 0\n' > "$W/bin/openssl"
chmod +x "$W/bin/"*

crt="$ROOTFS/etc/ssl/certs/site.local.com.crt"; key="$ROOTFS/etc/ssl/private/site.local.com.key"
generate() { # expected issuer, description; the environment is set by the caller
  : > "$LOG"; rm -rf "$ROOTFS"
  OUT=$(PATH="$W/bin:$PATH" TMPDIR="$W/tmp" bash "$SCRIPT" ssl-generate --domain=site.local.com --json 2>"$W/err") || fail "$2: exit $?: $OUT $(cat "$W/err")"
  local got
  got=$(printf '%s' "$OUT" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["issuer"], d["cert"], d["key"])') || fail "$2: not JSON: $OUT"
  [ "$got" = "$1 /etc/ssl/certs/site.local.com.crt /etc/ssl/private/site.local.com.key" ] || fail "$2: got $got"
  [ "$(grep -c -- '-install' "$LOG")" = 0 ] || fail "$2: ran mkcert -install"
  [ -z "$(ls -A "$W/tmp")" ] || fail "$2: left files behind: $(ls -A "$W/tmp")"
  if [ "$1" = openssl ]; then grep -Fq 'sudo openssl req -x509' "$LOG" || fail "$2: openssl was not run"
  else [ "$(grep -c 'sudo openssl' "$LOG")" = 0 ] || fail "$2: openssl ran as well"; fi
}

# This machine may have a real mkcert next to the system tools: PATH holds the stand-ins and links
# to the tools the script and this check use, nothing else.
mkdir "$W/sys"
for t in bash sh env awk sed grep tr cat rm mv ls mkdir chmod mktemp dirname uname test python3 systemctl; do
  real=$(command -v "$t" || true); [ "${real#/}" != "$real" ] || real=$(type -P "$t" || true)
  [ -z "$real" ] || ln -s "$real" "$W/sys/$t"
done
# shellcheck disable=SC2123 # replacing the search path is the point
PATH="$W/sys"
generate openssl "no mkcert"

mv "$W/bin/mkcert.off" "$W/bin/mkcert"
generate openssl "mkcert without a CA"
[ "$(grep -c -- '-cert-file' "$LOG")" = 0 ] || fail "mkcert ran without a CA, which would create one"

: > "$W/ca-alice/rootCA.pem"
generate mkcert "run by the user"
[ "$(cat "$crt")" = "cert for site.local.com by self" ] || fail "run by the user: wrong certificate: $(cat "$crt")"
[ "$(cat "$key")" = "key for site.local.com" ] || fail "run by the user: wrong key"
[ "$(python3 -c 'import os,sys; print(*[oct(os.stat(f).st_mode & 0o777) for f in sys.argv[1:]])' "$key" "$crt")" = "0o600 0o644" ] \
  || fail "wrong modes for the key and certificate"

# Through sudo: the CA is the caller's, and so is every read of the temporary files.
FAKE_UID=0 SUDO_USER=alice generate mkcert "through sudo"
[ "$(cat "$crt")" = "cert for site.local.com by alice" ] || fail "through sudo: root's own CA signed: $(cat "$crt")"
[ "$(grep '^mkcert' "$LOG" | grep -vc '^mkcert as alice:')" = 0 ] || fail "through sudo: mkcert ran as root"
[ "$(grep -c '^sudo -H -u alice cat ' "$LOG")" = 2 ] || fail "through sudo: root read the user's files itself: $(cat "$LOG")"
FAKE_UID=0 SUDO_USER=root CA_OF=root generate openssl "root with no caller and no CA"

# Unusable mkcert: openssl, with no half-written pair counted as success.
MKCERT_FAILS=1 generate openssl "mkcert fails"
UNTRUSTED=1 generate openssl "a CA nobody installed"
TEE_FAILS=1 generate openssl "the certificate cannot be installed"

for f in skills/wp-environments/SKILL.md commands/wp-create.md; do
  need_token "$f" 'run `mkcert -install`' "$f no longer forbids mkcert -install"
done

echo PASS
