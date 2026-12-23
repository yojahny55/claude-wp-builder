#!/usr/bin/env bash
# `wp-env-setup.sh doctor`: "the local site does not open" had no single diagnosis. The
# certificate, the hosts line, the vhost, whether the server loads that vhost and the PHP-FPM
# socket it names were each checked by hand. doctor reads all of them and changes nothing.
# Pinned here: it never calls sudo or writes, it reads the vhost's own block (not the file name
# and not a neighbour's block), what cannot be read is `unmeasured` and never `fail`, and the
# exit code follows from the states.
set -euo pipefail
. "$(dirname "$0")/../lib/assert.sh"
require_tool python3 openssl
cd "$(dirname "$0")/../.." || exit 1
. tests/lib/stub-path.sh
SCRIPT="${SCRIPT:-bin/wp-env-setup.sh}"
W=$(mktemp -d)
LISTENER=""
REAL_CHMOD=$(command -v chmod)
trap '[ -z "$LISTENER" ] || kill "$LISTENER" 2>/dev/null || true; "$REAL_CHMOD" -R u+rwx "$W"; "${STUB_REAL_RM:-rm}" -rf "$W"; stub_path_cleanup' EXIT

E="$W/etc"
mkdir -p "$E/nginx/conf.d" "$E/nginx/sites-available" "$E/ssl/certs" "$E/ssl/private" "$W/pem" \
  "$E/httpd/conf/extra" "$E/apache2/sites-available" "$E/apache2/sites-enabled" "$E/caddy" "$W/locked"

cert() { # name, days, SAN
  openssl req -x509 -newkey rsa:2048 -nodes -days "$2" -subj "/CN=$3" -addext "subjectAltName=DNS:$3" \
    -keyout "$W/pem/$1.key" -out "$W/pem/$1.crt" 2>/dev/null
}
cert good 365 site.local.com
cert soon 10 site.local.com
cert other 365 other.local.com
cat > "$W/pem/expired.crt" <<'PEM'
-----BEGIN CERTIFICATE-----
MIIBgTCCASegAwIBAgIUahInrFR/It3m8n2vWtrY+z2XgicwCgYIKoZIzj0EAwIw
GTEXMBUGA1UEAwwOc2l0ZS5sb2NhbC5jb20wHhcNMjAwMTAxMDAwMDAwWhcNMjAw
MjAxMDAwMDAwWjAZMRcwFQYDVQQDDA5zaXRlLmxvY2FsLmNvbTBZMBMGByqGSM49
AgEGCCqGSM49AwEHA0IABOjM/YIDPd2+rj8f9kVhrz5KyHNY+vsx7d69OdT3rBGV
B6SrWiVG5Io/8oYpLCjSt/BdG9GvnmSAW3Tt/MeYA0qjTTBLMB0GA1UdDgQWBBRS
vExeyoLgMEROV+XEhZRd+2b1gjAPBgNVHRMBAf8EBTADAQH/MBkGA1UdEQQSMBCC
DnNpdGUubG9jYWwuY29tMAoGCCqGSM49BAMCA0gAMEUCIHHLD/BGKigQcU2gdD9C
abIbum6HCNQQuUE6fxDnHQgJAiEAnW8JKCs1Z7v1VeUwggnDEVxi5/d2xlftLBlF
Q8w8WeI=
-----END CERTIFICATE-----
PEM
cp "$W/pem/good.key" "$W/pem/expired.key"
echo "not a certificate" > "$W/pem/broken.crt"; cp "$W/pem/good.key" "$W/pem/broken.key"

# A socket file, a listening TCP port and a port nobody listens on.
python3 - "$W" <<'PY' &
import socket, sys, time
w = sys.argv[1]
u = socket.socket(socket.AF_UNIX); u.bind(w + "/fpm.sock"); u.listen(1)
t = socket.socket(); t.bind(("127.0.0.1", 0)); t.listen(5)
c = socket.socket(); c.bind(("127.0.0.1", 0))
open(w + "/ports.tmp", "w").write("%d %d\n" % (t.getsockname()[1], c.getsockname()[1]))
import os; os.rename(w + "/ports.tmp", w + "/ports")
time.sleep(300)
PY
LISTENER=$!
for _ in $(seq 100); do [ -f "$W/ports" ] && break; sleep 0.1; done
read -r OPEN_PORT CLOSED_PORT < "$W/ports" || fail "harness: the listener did not start"

printf '127.0.0.1 localhost # noted.local.com\n127.0.0.1   www.site.local.com site.local.com # both\n#127.0.0.1 commented.local.com\n10.0.0.9 remote.local.com\n' > "$W/hosts"
printf 'http {\n  include /etc/nginx/conf.d/*.conf;\n}\n' > "$E/nginx/nginx.conf"

nginx_vhost() { # cert name, fastcgi_pass value
  cat <<CONF
server {
    listen 443 ssl;
    server_name neighbour.local.com;
    ssl_certificate /nonexistent/neighbour.crt;
    fastcgi_pass unix:/nonexistent/neighbour.sock;
}
server { listen 80; server_name site.local.com; return 301 https://\$server_name\$request_uri; }
server {
    listen 443 ssl;# attached comment
    add_header X-Frame-Options "SAMEORIGIN"; # see "docs"
    server_name www.site.local.com
        site.local.com;
    ssl_certificate $W/pem/$1.crt;
    ssl_certificate_key $W/pem/$1.key;
    location ~* "/uploads/[a-z]{2}/x;y" { deny all; }
    location ~ \.php\$ { fastcgi_pass $2; }
}
CONF
}

stub_path_init
"$STUB_REAL_RM" -f "$STUB_DIR/openssl"   # doctor must read real certificates; the rest stay stubbed
export WP_ENV_HOSTS_FILE="$W/hosts" WP_ENV_DOCTOR_ETC="$E"

doctor() { # expected exit, description, then the arguments
  local want="$1" what="$2"; shift 2
  run_stubbed bash "$SCRIPT" doctor "$@" --json
  [ "$STUB_RC" = "$want" ] || fail "$what: exit $STUB_RC, expected $want: $STUB_OUT"
  [ -z "$(stub_destructive_calls)" ] || fail "$what: doctor made a changing call: $(stub_destructive_calls)"
  printf '%s' "$STUB_OUT" > "$W/out.json"
  python3 -m json.tool "$W/out.json" >/dev/null 2>&1 || fail "$what: not valid JSON: $STUB_OUT"
}
state() { # check name, expected status, what
  local got
  got=$(python3 -c 'import json,sys
print(next((c["status"] for c in json.load(open(sys.argv[1]))["checks"] if c["name"] == sys.argv[2]), "missing"))' "$W/out.json" "$1")
  [ "$got" = "$2" ] || fail "$3: $1 is $got, expected $2: $STUB_OUT"
}
D=--domain=site.local.com
V="$E/nginx/conf.d/anything.conf"   # the file is found by what it serves, not by its name

# Everything right.
nginx_vhost good "unix:$W/fpm.sock" > "$V"
doctor 0 "healthy nginx site" "$D"
for c in vhost vhost-enabled certificate certificate-domain certificate-key hosts php-fpm; do state "$c" ok "healthy nginx site"; done
grep -Fq "\"web_server\": \"nginx\"" "$W/out.json" || fail "doctor does not say which server it read"

# Certificate: near expiry warns and does not fail; expired, wrong name, unreadable content fail.
nginx_vhost soon "unix:$W/fpm.sock" > "$V"; doctor 0 "certificate near expiry" "$D"; state certificate warn "near expiry"
nginx_vhost expired "unix:$W/fpm.sock" > "$V"; doctor 1 "expired certificate" "$D"; state certificate fail "expired"
nginx_vhost other "unix:$W/fpm.sock" > "$V"; doctor 1 "certificate for another domain" "$D"
state certificate ok "another domain"; state certificate-domain fail "another domain"
nginx_vhost broken "unix:$W/fpm.sock" > "$V"; doctor 1 "broken certificate" "$D"; state certificate fail "broken"
nginx_vhost missing "unix:$W/fpm.sock" > "$V"; doctor 1 "missing certificate" "$D"
state certificate fail "missing"; state certificate-key fail "missing"

# PHP-FPM.
nginx_vhost good "unix:$W/gone.sock" > "$V"; doctor 1 "missing socket" "$D"; state php-fpm fail "missing socket"
nginx_vhost good "127.0.0.1:$OPEN_PORT" > "$V"; doctor 0 "open port" "$D"; state php-fpm ok "open port"
nginx_vhost good "127.0.0.1:$CLOSED_PORT" > "$V"; doctor 1 "closed port" "$D"; state php-fpm fail "closed port"
nginx_vhost good "php_upstream" > "$V"; doctor 2 "named upstream" "$D"; state php-fpm unmeasured "named upstream"

nginx_vhost good 'unix:/run/php/$pool.sock' > "$V"; doctor 2 "socket path with a variable" "$D"; state php-fpm unmeasured "variable socket"

# Not readable is unmeasured, never fail. Root reads everything, so this half needs a normal user.
if [ "$(id -u)" != 0 ]; then
  cp_real=$(PATH="$STUB_ORIG_PATH" command -v cp)
  "$cp_real" "$W/pem/good.key" "$W/locked/k.key"; "$REAL_CHMOD" 000 "$W/locked"
  nginx_vhost good "unix:$W/fpm.sock" | sed "s#ssl_certificate_key $W/pem/good.key#ssl_certificate_key $W/locked/k.key#" > "$V"
  doctor 2 "key in an unreadable directory" "$D"; state certificate-key unmeasured "unreadable directory"
  # The same key behind a readable symlink: the target decides.
  "$(PATH="$STUB_ORIG_PATH" command -v ln)" -s locked/k.key "$W/link.key"
  nginx_vhost good "unix:$W/fpm.sock" | sed "s#ssl_certificate_key $W/pem/good.key#ssl_certificate_key $W/link.key#" > "$V"
  doctor 2 "symlink into an unreadable directory" "$D"; state certificate-key unmeasured "symlink into an unreadable directory"
  # And behind a symlinked directory.
  "$(PATH="$STUB_ORIG_PATH" command -v ln)" -s locked/sub "$W/dirlink"
  nginx_vhost good "unix:$W/fpm.sock" | sed "s#ssl_certificate_key $W/pem/good.key#ssl_certificate_key $W/dirlink/k.key#" > "$V"
  doctor 2 "symlinked unreadable directory" "$D"; state certificate-key unmeasured "symlinked unreadable directory"
  "$(PATH="$STUB_ORIG_PATH" command -v ln)" -s loop "$W/loop"
  nginx_vhost good "unix:$W/loop" > "$V"; doctor 1 "symlink loop" "$D"; state php-fpm fail "symlink loop"
  nginx_vhost good "unix:$W/fpm.sock" > "$V"; "$REAL_CHMOD" 000 "$E/nginx/nginx.conf"
  doctor 2 "unreadable nginx.conf" "$D" --web-server=nginx
  state vhost ok "unreadable nginx.conf"; state vhost-enabled unmeasured "unreadable nginx.conf"
  "$REAL_CHMOD" 644 "$E/nginx/nginx.conf"
fi

# A fail wins over an unmeasured.
nginx_vhost missing "php_upstream" > "$V"; doctor 1 "fail plus unmeasured" "$D"; state php-fpm unmeasured "fail plus unmeasured"

# The vhost file is there but the server does not load it.
"$STUB_REAL_RM" -f "$V"; nginx_vhost good "unix:$W/fpm.sock" > "$E/nginx/sites-available/site"
doctor 1 "vhost not enabled" "$D"; state vhost ok "not enabled"; state vhost-enabled fail "not enabled"
"$STUB_REAL_RM" -f "$E/nginx/sites-available/site"

# With no vhost to read, no certificate was named: nothing to fail.
doctor 2 "no configuration at all" "$D" --web-server=caddy
state vhost unmeasured "no configuration"; state certificate skip "no configuration"; state certificate-key skip "no configuration"

# Wildcard names: they serve the domain, a block naming it exactly wins, another suffix is no match.
wild() { printf 'server {\n listen 443 ssl;\n server_name %s;\n ssl_certificate %s;\n ssl_certificate_key %s;\n}\n' "$1" "$2" "$W/pem/good.key"; }
for name in '*.local.com' '.local.com' '.site.local.com'; do
  wild "$name" "$W/pem/good.crt" > "$V"; doctor 0 "wildcard $name" "$D"; state certificate ok "wildcard $name"
done
{ wild '*.local.com' /nonexistent/wild.crt; nginx_vhost good "unix:$W/fpm.sock"; } > "$V"
doctor 0 "exact name after a broken wildcard" "$D"; state certificate ok "exact name wins"
wild '*.other.com' "$W/pem/good.crt" > "$V"; doctor 1 "another suffix" "$D"; state vhost fail "another suffix"
"$STUB_REAL_RM" -f "$V"

# hosts: any position in a loopback line counts; a comment, another address and a longer name do not.
doctor 1 "no vhost at all" "$D"; state vhost fail "no vhost"; state hosts ok "no vhost"
for d in commented.local.com noted.local.com remote.local.com local.com ite.local.com; do
  doctor 1 "hosts for $d" "--domain=$d"; state hosts fail "hosts for $d"
done

# Apache on Arch: conf/extra, loaded by a relative Include, plain HTTP, no FPM named. Nothing to
# check is `skip`, and does not change the exit code.
printf 'ServerRoot "/etc/httpd"\nInclude conf/extra/httpd-*.conf\n' > "$E/httpd/conf/httpd.conf"
printf '<VirtualHost *:80>\n  ServerName www.site.local.com\n  ServerAlias site.local.com\n</VirtualHost>\n' > "$E/httpd/conf/extra/httpd-slug.conf"
doctor 0 "plain HTTP Apache vhost" "$D"
state vhost-enabled ok "Arch layout"; state certificate skip "plain HTTP"; state certificate-key skip "plain HTTP"; state php-fpm skip "no FPM named"
"$STUB_REAL_RM" -f "$E/httpd/conf/extra/httpd-slug.conf" "$E/httpd/conf/httpd.conf"

# Apache on Debian: sites-available is served only once it is linked in sites-enabled.
printf 'IncludeOptional sites-enabled/*.conf\n' > "$E/apache2/apache2.conf"
cat > "$E/apache2/sites-available/site.local.com.conf" <<CONF
<VirtualHost *:443>
  ServerName https://site.local.com:443
  SSLEngine on
  SSLCertificateFile "$W/pem/good.crt"
  SSLCertificateKeyFile $W/pem/good.key
  <FilesMatch \.php$>
    SetHandler "proxy:unix:$W/fpm.sock|fcgi://localhost"
  </FilesMatch>
</VirtualHost>
CONF
doctor 1 "Debian site not enabled" "$D" --web-server=apache; state vhost-enabled fail "a2ensite missing"
"$(PATH="$STUB_ORIG_PATH" command -v ln)" -s ../sites-available/site.local.com.conf "$E/apache2/sites-enabled/site.local.com.conf"
doctor 0 "Debian site enabled" "$D" --web-server=apache
state vhost-enabled ok "a2ensite"; state php-fpm ok "Apache proxy:unix"; state certificate ok "Apache"

# Caddy: `tls internal` keeps no certificate file of its own.
printf 'site.local.com {\n  tls internal\n  php_fastcgi unix/%s\n  @x path_regexp a{2}\n}\n' "$W/fpm.sock" > "$E/caddy/Caddyfile"
doctor 0 "Caddy" "$D" --web-server=caddy; state certificate skip "tls internal"; state php-fpm ok "php_fastcgi"

# Usage errors exit 1 and act on nothing.
for bad in "" "--domain=../x" "--domain=site.local.com --web-server=lighttpd" "--domain=site.local.com --fix"; do
  # shellcheck disable=SC2086 # each case is a list of arguments
  run_stubbed bash "$SCRIPT" doctor $bad
  [ "$STUB_RC" = 1 ] || fail "doctor $bad: exit $STUB_RC, expected 1"
  [ -z "$(stub_destructive_calls)" ] || fail "doctor $bad: made a changing call"
done

# The human output carries the same verdict, and the consumers name the command.
run_stubbed bash "$SCRIPT" doctor "$D" --web-server=caddy
[ "$STUB_RC" = 0 ] && grep -Fq 'php-fpm' <<<"$STUB_OUT" || fail "the text output lost the checks: $STUB_OUT"
need_token commands/wp-debug.md '${CLAUDE_PLUGIN_ROOT}/bin/wp-env-setup.sh doctor --domain=' "/wp-debug no longer runs doctor"
! grep -Eq '(^|[^}/])bin/wp-env-setup\.sh' commands/wp-debug.md || fail "/wp-debug names wp-env-setup.sh by a relative path"
need_token skills/wp-environments/SKILL.md '| `doctor` |' "wp-environments no longer documents doctor"

echo PASS
