#!/usr/bin/env bash
# wp-env-setup.sh — System-level operations for WordPress local development
# Part of claude-wp-builder plugin
set -euo pipefail

VERSION="1.0.0"

# Color codes
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Globals
JSON_OUTPUT=false
OS=""
PKG_MANAGER=""

##############################################################################
# Utility functions
##############################################################################

print_status() { if [[ "$JSON_OUTPUT" == "false" ]]; then echo -e "${BLUE}[INFO]${NC} $1"; fi; }
print_success() { if [[ "$JSON_OUTPUT" == "false" ]]; then echo -e "${GREEN}[OK]${NC} $1"; fi; }
print_warning() { if [[ "$JSON_OUTPUT" == "false" ]]; then echo -e "${YELLOW}[WARN]${NC} $1"; fi; }
print_error() { if [[ "$JSON_OUTPUT" == "false" ]]; then echo -e "${RED}[ERROR]${NC} $1"; fi; }

# A domain ends up in sudo rm paths, /etc/hosts, a sed regex and an openssl
# subject, so it is checked before any command acts on it: lowercase letters,
# digits, dots and hyphens only, starting and ending alphanumeric. That rules out
# "/", "..", spaces, regex metacharacters and shell syntax in one place.
validate_domain() {
    local domain="$1"
    if [[ ! "$domain" =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*$ ]]; then
        print_error "Invalid domain '$domain': use lowercase letters, digits, dots and hyphens only"
        exit 1
    fi
}

# The RHEL-style Apache layout is chosen by whether this directory exists. Overridable so a
# test can select the layout; it only decides WHICH fixed /etc path is written, never where.
HTTPD_LAYOUT_PROBE="${WP_ENV_HTTPD_LAYOUT_PROBE:-/etc/httpd/conf.d}"

# Web servers native-setup knows how to configure.
validate_web_server() {
    case "$1" in
        nginx|apache|caddy) ;;
        *) print_error "Unknown web server '$1': use nginx, apache or caddy"; exit 1;;
    esac
}

# Root writes a vhost to --dest, so it must sit under a web server's config tree, with no ".."
# component that could climb out of it. Shared by vhost-install and native-setup.
validate_vhost_dest() {
    local dest="$1"
    if [[ ! "$dest" =~ ^/etc/(nginx|httpd|apache2|caddy)/[^[:space:]]+$ || "$dest" =~ (^|/)\.\.(/|$) ]]; then
        print_error "Refusing --dest outside /etc/{nginx,httpd,apache2,caddy}/: $dest"
        exit 1
    fi
}

# hosts file path; overridable so tests never touch the real /etc/hosts
HOSTS_FILE="${WP_ENV_HOSTS_FILE:-/etc/hosts}"

# True when HOSTS_FILE has a 127.0.0.1 line for exactly this domain (anchored,
# so foo.local does not match foo.local.es or myfoo.local). Domain is already
# validated, so only the dots need escaping.
hosts_has_domain() {
    local escaped="${1//./\\.}"
    grep -Eq "^127\.0\.0\.1[[:space:]]+${escaped}([[:space:]]|\$)" "$HOSTS_FILE" 2>/dev/null
}

detect_os() {
    if [[ -f /etc/fedora-release ]]; then
        OS="fedora"; PKG_MANAGER="dnf"
    elif [[ -f /etc/redhat-release ]]; then
        OS="rhel"; PKG_MANAGER="dnf"
    elif [[ -f /etc/debian_version ]]; then
        if grep -qi ubuntu /etc/os-release 2>/dev/null; then
            OS="ubuntu"; PKG_MANAGER="apt"
        else
            OS="debian"; PKG_MANAGER="apt"
        fi
    elif [[ "$(uname)" == "Darwin" ]]; then
        OS="macos"; PKG_MANAGER="brew"
    else
        OS="unknown"; PKG_MANAGER="unknown"
    fi
}

get_version() {
    local cmd="$1"
    if command -v "$cmd" &>/dev/null; then
        "$cmd" --version 2>/dev/null | sed -n 1p | sed -n 's/.*\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\).*/\1/p' | sed -n 1p || echo "unknown"
    else
        echo ""
    fi
}

# Prints true/false and returns the same state (0 running, 1 not), so `a || b` works.
is_running() {
    local service="$1" up=1
    if [[ "$OS" == "macos" ]]; then
        brew services list 2>/dev/null | grep "$service" | grep -c "started" >/dev/null && up=0
    else
        systemctl is-active "$service" &>/dev/null && up=0
    fi
    if [[ $up -eq 0 ]]; then echo "true"; else echo "false"; fi
    return $up
}

# True when any of the named services runs; prints one true/false.
any_running() {
    local s
    for s in "$@"; do
        if is_running "$s" >/dev/null; then echo "true"; return 0; fi
    done
    echo "false"
}

##############################################################################
# detect — Detect available tools (no sudo required)
##############################################################################

cmd_detect() {
    detect_os

    # Web servers
    local nginx_installed=false nginx_version="" nginx_running=false
    local apache_installed=false apache_version="" apache_running=false
    local caddy_installed=false caddy_version="" caddy_running=false

    if command -v nginx &>/dev/null; then
        nginx_installed=true
        nginx_version=$(nginx -v 2>&1 | sed -n 's/.*\/\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\).*/\1/p' || echo "unknown")
        nginx_running=$(is_running nginx || true)
    fi

    if command -v httpd &>/dev/null || command -v apache2 &>/dev/null; then
        apache_installed=true
        apache_version=$( (httpd -v 2>/dev/null || apache2 -v 2>/dev/null) | sed -n 1p | sed -n 's/.*\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\).*/\1/p'  )
        [[ -z "$apache_version" ]] && apache_version="unknown"
        if [[ "$OS" == "fedora" ]] || [[ "$OS" == "rhel" ]]; then
            apache_running=$(is_running httpd || true)
        else
            apache_running=$(is_running apache2 || true)
        fi
    fi

    if command -v caddy &>/dev/null; then
        caddy_installed=true
        caddy_version=$(get_version caddy)
        caddy_running=$(is_running caddy || true)
    fi

    # PHP
    local php_active="" php_versions="[]" php_extensions="[]"
    if command -v php &>/dev/null; then
        php_active=$(php -r "echo PHP_MAJOR_VERSION.'.'.PHP_MINOR_VERSION;" 2>/dev/null || echo "")
        php_extensions=$(php -m 2>/dev/null | grep -E '^(mysql|curl|mbstring|xml|gd|zip|intl|json|openssl|pdo)' | sort | awk '{printf "\"%s\",", $0}' | sed 's/,$//' || echo "")
        php_extensions="[${php_extensions}]"

        # Detect available PHP versions
        local versions=()
        if [[ "$OS" == "macos" ]]; then
            for v in $(brew list 2>/dev/null | sed -n 's/.*php@\([0-9.]*\)/\1/p' | sort -V); do versions+=("\"$v\""); done
        else
            for dir in /etc/php/*/; do
                [[ -d "$dir" ]] && versions+=("\"$(basename "$dir")\"")
            done
            # Also check alternatives
            if [[ ${#versions[@]} -eq 0 ]] && command -v php &>/dev/null; then
                versions+=("\"$php_active\"")
            fi
        fi
        php_versions="[$(IFS=,; echo "${versions[*]:-\"$php_active\"}")]"
    fi

    # Docker
    local docker_installed=false docker_version="" docker_compose=false
    if command -v docker &>/dev/null; then
        docker_installed=true
        docker_version=$(get_version docker)
        (docker compose version &>/dev/null || docker-compose --version &>/dev/null) && docker_compose=true
    fi

    # Dev tools
    local ddev_installed=false lando_installed=false wpenv_installed=false wpcli_installed=false
    local ddev_version="" lando_version="" wpcli_version=""

    command -v ddev &>/dev/null && ddev_installed=true && ddev_version=$(get_version ddev)
    command -v lando &>/dev/null && lando_installed=true && lando_version=$(get_version lando)
    command -v npx &>/dev/null && npx --no-install wp-env --version &>/dev/null 2>&1 && wpenv_installed=true
    if command -v wp &>/dev/null; then
        wpcli_installed=true
        wpcli_version=$(wp --version 2>/dev/null | sed -n 's/.*\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\).*/\1/p' || echo "unknown")
    fi

    # Database
    local mariadb_installed=false mariadb_version="" mariadb_running=false
    local mysql_installed=false mysql_version="" mysql_running=false

    if command -v mariadb &>/dev/null || (command -v mysql &>/dev/null && mysql --version 2>/dev/null | grep -ci mariadb >/dev/null); then
        mariadb_installed=true
        mariadb_version=$(mariadb --version 2>/dev/null | sed -n 's/.*\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\).*/\1/p' | sed -n 1p || echo "unknown")
        mariadb_running=$(any_running mariadb mysql)
    elif command -v mysql &>/dev/null; then
        mysql_installed=true
        mysql_version=$(mysql --version 2>/dev/null | sed -n 's/.*\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\).*/\1/p' | sed -n 1p || echo "unknown")
        mysql_running=$(any_running mysql mysqld)
    fi

    # Output JSON
    cat <<JSONEOF
{
  "os": "$OS",
  "package_manager": "$PKG_MANAGER",
  "web_servers": {
    "nginx": { "installed": $nginx_installed, "version": "$nginx_version", "running": $nginx_running },
    "apache": { "installed": $apache_installed, "version": "$apache_version", "running": $apache_running },
    "caddy": { "installed": $caddy_installed, "version": "$caddy_version", "running": $caddy_running }
  },
  "php": {
    "versions": $php_versions,
    "active": "$php_active",
    "extensions": $php_extensions
  },
  "docker": {
    "installed": $docker_installed,
    "version": "$docker_version",
    "compose": $docker_compose
  },
  "tools": {
    "ddev": { "installed": $ddev_installed, "version": "$ddev_version" },
    "lando": { "installed": $lando_installed, "version": "$lando_version" },
    "wp-env": { "installed": $wpenv_installed },
    "wp-cli": { "installed": $wpcli_installed, "version": "$wpcli_version" }
  },
  "database": {
    "mariadb": { "installed": $mariadb_installed, "version": "$mariadb_version", "running": $mariadb_running },
    "mysql": { "installed": $mysql_installed, "version": "$mysql_version", "running": $mysql_running }
  }
}
JSONEOF
}

##############################################################################
# php-list — List available PHP versions (no sudo required)
##############################################################################

cmd_php_list() {
    detect_os
    local versions=()

    if [[ "$OS" == "macos" ]]; then
        for v in $(brew list 2>/dev/null | sed -n 's/.*php@\([0-9.]*\)/\1/p' | sort -V); do
            versions+=("$v")
        done
    else
        for dir in /etc/php/*/; do
            [[ -d "$dir" ]] && versions+=("$(basename "$dir")")
        done
    fi

    # Fallback to current version
    if [[ ${#versions[@]} -eq 0 ]] && command -v php &>/dev/null; then
        versions+=("$(php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;')")
    fi

    if [[ "$JSON_OUTPUT" == "true" ]]; then
        printf '{"versions": ['; local first=true
        for v in ${versions[@]+"${versions[@]}"}; do
            [[ "$first" == "true" ]] && first=false || printf ','
            printf '"%s"' "$v"
        done
        printf ']}\n'
    else
        echo "Available PHP versions:"
        for v in ${versions[@]+"${versions[@]}"}; do echo "  - $v"; done
    fi
}

##############################################################################
# ssl-generate — Generate a local SSL cert (requires sudo)
#
# With mkcert installed and its CA trusted by the system, the certificate is signed by
# that CA, so the browser trusts it. Otherwise openssl signs it itself, and the
# browser warns. mkcert is never installed and `mkcert -install` is never run:
# that writes to the system and browser trust stores, which is the user's call.
##############################################################################

# Runs a command as the person at the keyboard. /wp-create calls this script through sudo, and
# root has a mkcert CA of its own that no browser of theirs trusts.
as_invoking_user() {
    if [[ "$(id -u)" == 0 && -n "${SUDO_USER:-}" && "$SUDO_USER" != "root" ]]; then
        sudo -H -u "$SUDO_USER" "$@"
    else
        "$@"
    fi
}

# Issues the certificate with mkcert into the given cert and key paths. Returns 1, having said
# why when it is worth saying, if mkcert cannot be used; the caller then falls back to openssl.
ssl_issue_mkcert() {
    local domain="$1" cert="$2" key="$3" caroot tmp said issued=false
    command -v mkcert &>/dev/null || return 1
    caroot=$(as_invoking_user mkcert -CAROOT 2>/dev/null) || caroot=""
    if [[ -z "$caroot" ]] || ! as_invoking_user test -f "$caroot/rootCA.pem"; then
        print_status "mkcert is installed but has no CA. Run 'mkcert -install' yourself to get certificates the browser trusts."
        return 1
    fi

    tmp=$(as_invoking_user mktemp -d) || return 1
    # mkcert creates a CA the first time it issues anything, so a CA that exists is not yet one
    # the system trusts. It says so while issuing; such a certificate is no better than openssl's.
    said=$(as_invoking_user mkcert -cert-file "$tmp/cert.pem" -key-file "$tmp/key.pem" "$domain" 2>&1) || said="failed"
    # The files belong to the user, so the user reads them and root only writes: root opening a
    # path in a directory someone else controls could be pointed at any file.
    if [[ "$said" == *"not installed in the system trust store"* ]]; then
        print_warning "The mkcert CA is not trusted by this system; using openssl. Run 'mkcert -install' yourself to change that."
    elif [[ "$said" != "failed" ]] \
        && as_invoking_user test -s "$tmp/cert.pem" && as_invoking_user test -s "$tmp/key.pem" \
        && sudo install -m 600 /dev/null "$key" \
        && as_invoking_user cat "$tmp/key.pem" | sudo tee "$key" >/dev/null \
        && sudo install -m 644 /dev/null "$cert" \
        && as_invoking_user cat "$tmp/cert.pem" | sudo tee "$cert" >/dev/null; then
        issued=true
    else
        print_warning "mkcert could not issue a certificate for $domain; using openssl"
    fi
    as_invoking_user rm -rf "$tmp"
    [[ "$issued" == "true" ]]
}

cmd_ssl_generate() {
    local domain=""
    for arg in "$@"; do
        case $arg in --domain=*) domain="${arg#*=}";; esac
    done

    [[ -z "$domain" ]] && { print_error "Usage: wp-env-setup.sh ssl-generate --domain=example.local.com"; exit 1; }
    validate_domain "$domain"

    detect_os
    local cert_dir="/etc/ssl/certs"
    local key_dir="/etc/ssl/private" issuer="mkcert"

    print_status "Generating SSL certificate for $domain..."

    if ! ssl_issue_mkcert "$domain" "$cert_dir/$domain.crt" "$key_dir/$domain.key"; then
        issuer="openssl"
        sudo openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
            -keyout "$key_dir/$domain.key" \
            -out "$cert_dir/$domain.crt" \
            -subj "/C=US/ST=Local/L=Local/O=Local Dev/OU=Local Dev/CN=$domain" \
            -addext "subjectAltName=DNS:$domain"

        # Trust the certificate on macOS
        if [[ "$OS" == "macos" ]]; then
            sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain "$cert_dir/$domain.crt"
        fi
    fi

    print_success "SSL certificate generated for $domain with $issuer"

    if [[ "$JSON_OUTPUT" == "true" ]]; then
        echo "{\"cert\": \"$cert_dir/$domain.crt\", \"key\": \"$key_dir/$domain.key\", \"issuer\": \"$issuer\"}"
    fi
}

##############################################################################
# hosts-add / hosts-remove — Manage /etc/hosts entries (requires sudo)
##############################################################################

cmd_hosts_add() {
    local domain=""
    for arg in "$@"; do
        case $arg in --domain=*) domain="${arg#*=}";; esac
    done

    [[ -z "$domain" ]] && { print_error "Usage: wp-env-setup.sh hosts-add --domain=example.local.com"; exit 1; }
    validate_domain "$domain"

    if hosts_has_domain "$domain"; then
        print_warning "$domain already exists in $HOSTS_FILE"
    else
        echo "127.0.0.1 $domain" | sudo tee -a "$HOSTS_FILE" > /dev/null
        print_success "Added $domain to $HOSTS_FILE"
    fi
}

cmd_hosts_remove() {
    local domain=""
    for arg in "$@"; do
        case $arg in --domain=*) domain="${arg#*=}";; esac
    done

    [[ -z "$domain" ]] && { print_error "Usage: wp-env-setup.sh hosts-remove --domain=example.local.com"; exit 1; }
    validate_domain "$domain"

    if hosts_has_domain "$domain"; then
        local escaped="${domain//./\\.}"
        sudo sed -i.bak -E "/^127\.0\.0\.1[[:space:]]+${escaped}([[:space:]]|\$)/d" "$HOSTS_FILE"
        print_success "Removed $domain from $HOSTS_FILE"
    else
        print_warning "$domain not found in $HOSTS_FILE"
    fi
}

##############################################################################
# permissions — Set WordPress file/folder permissions (requires sudo)
##############################################################################

cmd_permissions() {
    local path="" web_user=""
    for arg in "$@"; do
        case $arg in
            --path=*) path="${arg#*=}";;
            --web-user=*) web_user="${arg#*=}";;
        esac
    done

    [[ -z "$path" ]] && { print_error "Usage: wp-env-setup.sh permissions --path=/var/www/html/site [--web-user=nginx]"; exit 1; }
    [[ ! -d "$path" ]] && { print_error "Directory not found: $path"; exit 1; }
    path=$(realpath -- "$path") || { print_error "Cannot resolve path: $path"; exit 1; }
    if [[ "$path" == "/" || "$path" == "${HOME:-}" || "$path" == "$(realpath -- "${HOME:-/nonexistent}" 2>/dev/null || true)" ]]; then
        print_error "Refusing to change permissions on $path"
        exit 1
    fi
    if [[ ! -f "$path/wp-config.php" && ! -d "$path/wp-content" ]]; then
        print_error "Not a WordPress directory (no wp-config.php or wp-content/): $path"
        exit 1
    fi
    if [[ -n "$web_user" && ! "$web_user" =~ ^[a-z_][a-z0-9_-]*$ ]]; then
        print_error "Invalid --web-user '$web_user'"
        exit 1
    fi

    detect_os
    if [[ -z "$web_user" ]]; then
        case "$OS" in
            fedora|rhel) web_user="nginx";;
            ubuntu|debian) web_user="www-data";;
            macos) web_user="$(whoami)";;
            *) web_user="www-data";;
        esac
    fi

    print_status "Setting permissions for $path (web user: $web_user)..."

    # .git and node_modules are pruned: their ownership and executable bits are not ours to reset.
    # chown without -R still follows a symlink given as an operand, so only real directories and
    # files are listed (a symlink to /etc/shadow is skipped) and -h keeps it off any link that races in.
    # -execdir applies each change relative to the directory find is visiting, which closes the race on
    # intermediate directories: an ancestor swapped for a symlink after the listing is not followed.
    # GNU chmod has no -h, so a leaf swapped for a symlink between find's stat and the exec remains a
    # narrow residual risk; the type test and the change are one pass, which keeps that window small.
    # -execdir refuses to run when PATH holds a relative or empty entry, and sudo may keep the caller's
    # PATH, so find runs under a fixed absolute PATH.
    local safe_path="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
    sudo env PATH="$safe_path" find "$path" \( -name .git -o -name node_modules \) -prune -o \( -type d -o -type f \) -execdir chown -h "$web_user:$web_user" {} +
    sudo env PATH="$safe_path" find "$path" \( -name .git -o -name node_modules \) -prune -o -type d -execdir chmod 755 {} +
    sudo env PATH="$safe_path" find "$path" \( -name .git -o -name node_modules \) -prune -o -type f -execdir chmod 644 {} +

    # Writable directories: type check and chmod in one find pass; a symlink is excluded by type.
    mkdir -p "$path/wp-content/uploads"
    for dir in uploads plugins themes cache; do
        if [[ -L "$path/wp-content/$dir" ]]; then
            print_warning "wp-content/$dir is a symlink; leaving its permissions alone"
        else
            sudo env PATH="$safe_path" find "$path/wp-content" -mindepth 1 -maxdepth 1 -name "$dir" -type d -execdir chmod 775 {} +
        fi
    done

    # Add current user to web group
    local current_user
    current_user=$(whoami)
    if [[ "$OS" != "macos" ]] && [[ "$current_user" != "$web_user" ]]; then
        sudo usermod -a -G "$web_user" "$current_user" 2>/dev/null || true
    fi

    print_success "Permissions set for $path"
}

##############################################################################
# php-install — Install PHP version (requires sudo)
##############################################################################

cmd_php_install() {
    local version=""
    for arg in "$@"; do
        case $arg in --version=*) version="${arg#*=}";; esac
    done

    [[ -z "$version" ]] && { print_error "Usage: wp-env-setup.sh php-install --version=8.3"; exit 1; }

    detect_os
    print_status "Installing PHP $version..."

    local extensions="cli fpm mysql curl mbstring xml gd zip intl"

    case "$OS" in
        fedora|rhel)
            # shellcheck disable=SC2046 # word splitting is the point: one package argument per extension
            sudo dnf install -y "php${version//./}" $(echo "$extensions" | sed "s/[^ ]*/php${version//./}-&/g") || {
                # Try remi repo format
                # shellcheck disable=SC2046 # word splitting is the point: one package argument per extension
                sudo dnf install -y "php$version" $(echo "$extensions" | sed "s/[^ ]*/php$version-php-&/g")
            }
            ;;
        ubuntu|debian)
            # Add ondrej PPA if not present
            if ! ls /etc/apt/sources.list.d/*ondrej* &>/dev/null; then
                sudo add-apt-repository -y ppa:ondrej/php 2>/dev/null || true
                sudo apt update
            fi
            # shellcheck disable=SC2046 # word splitting is the point: one package argument per extension
            sudo apt install -y "php$version" $(echo "$extensions" | sed "s/[^ ]*/php$version-&/g")
            ;;
        macos)
            brew install "php@$version"
            brew link "php@$version" --force
            ;;
        *)
            print_error "Unsupported OS for PHP installation: $OS"
            exit 1
            ;;
    esac

    print_success "PHP $version installed"
}

##############################################################################
# service-reload — Reload web server (requires sudo)
##############################################################################

cmd_service_reload() {
    local service=""
    for arg in "$@"; do
        case $arg in --service=*) service="${arg#*=}";; esac
    done

    [[ -z "$service" ]] && { print_error "Usage: wp-env-setup.sh service-reload --service=nginx"; exit 1; }

    case "$service" in
        nginx|apache|apache2|httpd|caddy|php-fpm*|php[0-9]*-fpm) ;;
        *) print_error "Refusing to reload unknown service '$service'"; exit 1;;
    esac

    detect_os
    print_status "Reloading $service..."

    if [[ "$OS" == "macos" ]]; then
        brew services restart "$service"
    else
        local svc_name="$service"
        [[ "$service" == "apache" && ("$OS" == "fedora" || "$OS" == "rhel") ]] && svc_name="httpd"
        [[ "$service" == "apache" && ("$OS" == "ubuntu" || "$OS" == "debian") ]] && svc_name="apache2"
        sudo systemctl reload "$svc_name" 2>/dev/null || sudo systemctl restart "$svc_name"
    fi

    print_success "$service reloaded"
}

##############################################################################
# vhost-install — Install a vhost config file with correct ownership,
# permissions, and SELinux context (requires sudo)
#
# This is the safe way to deploy a generated config from a staging location
# (typically /tmp/x.conf written by Claude) into the web server's conf.d
# directory. On Fedora/RHEL/CentOS with SELinux enforcing, files moved from
# /tmp inherit the user_tmp_t label and nginx/apache (running as confined
# domains) cannot read them — reload fails with "(13: Permission denied)".
# This command runs restorecon to apply the correct httpd_config_t label.
##############################################################################

cmd_vhost_install() {
    local src="" dest=""
    for arg in "$@"; do
        case $arg in
            --src=*)  src="${arg#*=}";;
            --dest=*) dest="${arg#*=}";;
        esac
    done

    [[ -z "$src" || -z "$dest" ]] && {
        print_error "Usage: wp-env-setup.sh vhost-install --src=/tmp/x.conf --dest=/etc/nginx/conf.d/x.conf"
        exit 1
    }
    [[ ! -f "$src" ]] && { print_error "Source file not found: $src"; exit 1; }
    validate_vhost_dest "$dest"

    # Install atomically with correct mode + owner. `install` is preferable to
    # `mv`/`cp` because it sets all three in one call without race windows.
    sudo install -m 644 -o root -g root "$src" "$dest" || {
        print_error "Failed to install $src → $dest"
        exit 1
    }

    # Fix SELinux context if SELinux is enforcing.
    # On Debian/Ubuntu this is a no-op (no getenforce/restorecon).
    if command -v getenforce >/dev/null 2>&1 && command -v restorecon >/dev/null 2>&1; then
        local mode
        mode=$(getenforce 2>/dev/null || echo "Disabled")
        if [[ "$mode" != "Disabled" ]]; then
            sudo restorecon -F "$dest" >/dev/null 2>&1 || true
            print_status "Applied SELinux context to $dest (enforcing mode: $mode)"
        fi
    fi

    print_success "Installed vhost: $dest"

    # Clean up source if it was staged in /tmp
    if [[ "$src" == /tmp/* ]]; then
        rm -f "$src" 2>/dev/null || true
    fi
}

##############################################################################
# native-setup — Full native vhost + SSL + hosts (requires sudo)
##############################################################################

cmd_native_setup() {
    local domain="" document_root="" web_server="" template_dir="" vhost_src=""
    local ssl=true
    for arg in "$@"; do
        case $arg in
            --domain=*) domain="${arg#*=}";;
            --document-root=*) document_root="${arg#*=}";;
            --web-server=*) web_server="${arg#*=}";;
            --template-dir=*) template_dir="${arg#*=}";;
            --vhost-src=*) vhost_src="${arg#*=}";;
            --no-ssl) ssl=false;;
        esac
    done

    [[ -z "$domain" || -z "$document_root" || -z "$web_server" ]] && {
        print_error "Usage: wp-env-setup.sh native-setup --domain=x --document-root=x --web-server=nginx|apache|caddy [--vhost-src=/tmp/x.conf] [--template-dir=x] [--no-ssl]"
        exit 1
    }
    validate_domain "$domain"
    validate_web_server "$web_server"

    detect_os

    # Work out and validate the vhost destination before anything runs under sudo, so a refusal
    # leaves no certificate and no hosts entry behind.
    local dest="" debian_apache=false
    if [[ -n "$vhost_src" ]]; then
        case "$web_server" in
            nginx)  dest="/etc/nginx/conf.d/$domain.conf";;
            apache)
                if [[ -d "$HTTPD_LAYOUT_PROBE" ]]; then
                    dest="/etc/httpd/conf.d/$domain.conf"
                else
                    dest="/etc/apache2/sites-available/$domain.conf"
                    debian_apache=true
                fi
                ;;
            caddy)
                print_error "--vhost-src is not supported for caddy (configs append to Caddyfile). Install manually."
                return 1
                ;;
        esac
        validate_vhost_dest "$dest"
    fi

    # SSL
    if [[ "$ssl" == "true" && "$web_server" != "caddy" ]]; then
        cmd_ssl_generate --domain="$domain"
    fi

    # Hosts
    cmd_hosts_add --domain="$domain"

    # Vhost config — if --vhost-src is provided, install it; otherwise print
    # guidance for Claude to write the config and then call vhost-install.
    if [[ -n "$vhost_src" ]]; then
        cmd_vhost_install --src="$vhost_src" --dest="$dest"
        # Debian keeps vhosts in sites-available; they are served only once enabled.
        if [[ "$debian_apache" == "true" ]]; then
            sudo a2enmod ssl proxy_fcgi rewrite
            sudo a2ensite "$domain"
        fi
    else
        print_status "Web server config should be generated by Claude from templates and placed in the appropriate directory."
        print_status "Tip: use 'wp-env-setup.sh vhost-install --src=/tmp/x.conf --dest=...' to install with correct SELinux context."
        print_status "For nginx: /etc/nginx/conf.d/$domain.conf"
        print_status "For apache: /etc/httpd/conf.d/$domain.conf or /etc/apache2/sites-available/$domain.conf"
        print_status "For caddy: append to /etc/caddy/Caddyfile"
    fi

    # Reload
    cmd_service_reload --service="$web_server"
}

##############################################################################
# native-remove — Remove vhost + SSL + hosts (requires sudo)
##############################################################################

cmd_native_remove() {
    local domain="" web_server=""
    for arg in "$@"; do
        case $arg in
            --domain=*) domain="${arg#*=}";;
            --web-server=*) web_server="${arg#*=}";;
        esac
    done

    [[ -z "$domain" ]] && { print_error "Usage: wp-env-setup.sh native-remove --domain=x [--web-server=nginx]"; exit 1; }
    validate_domain "$domain"

    detect_os

    # Remove SSL certs
    sudo rm -f "/etc/ssl/certs/$domain.crt" "/etc/ssl/private/$domain.key"
    print_success "Removed SSL certificates for $domain"

    # Remove hosts entry
    cmd_hosts_remove --domain="$domain"

    # Remove vhost (best effort)
    sudo rm -f "/etc/nginx/conf.d/$domain.conf"
    sudo rm -f "/etc/httpd/conf.d/$domain.conf"
    sudo rm -f "/etc/apache2/sites-available/$domain.conf"
    sudo rm -f "/etc/apache2/sites-enabled/$domain.conf"

    print_success "Removed native setup for $domain"

    [[ -n "$web_server" ]] && cmd_service_reload --service="$web_server"
}

##############################################################################
# doctor — Why a local site does not open (read only, no sudo required)
#
# Reads what the web server reads: starting at its main config it follows the
# includes, finds the block that serves the domain, and checks the certificate,
# key and PHP-FPM address that block names. What cannot be read without root is
# `unmeasured`, never `fail`.
# Exit: 0 nothing failed, 1 a check failed (or usage), 2 nothing failed but
# something could not be measured.
##############################################################################

# Config tree doctor reads; overridable so a test can build its own.
DOCTOR_ETC="${WP_ENV_DOCTOR_ETC:-/etc}"
SEP=$'\037'

# Prints "exists", "missing" or "unknown" (a directory on the way cannot be entered). A symlink
# that does not resolve, the path itself or a parent, is judged by where it points.
path_state() {
    local path="$1" target hops=0
    if [[ -e "$path" ]]; then echo "exists"; return; fi
    while [[ "$path" != "/" && "$path" != "." ]]; do
        if [[ -d "$path" ]]; then
            if [[ -x "$path" ]]; then echo "missing"; else echo "unknown"; fi
            return
        fi
        if [[ -L "$path" && $hops -lt 8 ]] && target=$(readlink -- "$path"); then
            hops=$((hops + 1))
            [[ "$target" == /* ]] || target="$(dirname -- "$path")/$target"
            path="$target"
        else
            path=$(dirname -- "$path")
        fi
    done
    echo "missing"
}

# Include patterns named by the given config files, one per line.
doctor_include_patterns() {
    local server="$1"; shift
    awk -v server="$server" '
        { sub(/^[ \t]+/, ""); sub(/(^|[ \t])#.*/, "") }
        server == "apache" && tolower($1) ~ /^include(optional)?$/ { sub(/^[^ \t]+[ \t]+/, ""); print_it($0) }
        server == "caddy" && $1 == "import" { print_it($2) }
        server == "nginx" {
            line = $0
            while (match(line, /(^|[ \t{;])include[ \t]+[^;]+;/)) {
                inc = substr(line, RSTART, RLENGTH); line = substr(line, RSTART + RLENGTH)
                sub(/^.?include[ \t]+/, "", inc); sub(/^[ \t]+/, "", inc); sub(/;$/, "", inc); print_it(inc)
            }
        }
        function print_it(p) { gsub(/^["'\'']|["'\'' \t\r]+$/, "", p); if (p != "") print p }
    ' "$@" 2>/dev/null || true
}

# Sets DOCTOR_LOADED to every config file the server loads, main config first, and
# DOCTOR_UNREADABLE to how many files or directories on the way could not be read.
doctor_loaded_files() {
    local server="$1" main="$2" root="$3"
    local seen=$'\n' pattern file dir depth
    local level=("$main") next=()
    DOCTOR_LOADED=(); DOCTOR_UNREADABLE=0
    for depth in 1 2 3 4 5 6; do
        next=()
        for file in "${level[@]}"; do
            case "$seen" in *$'\n'"$file"$'\n'*) continue;; esac
            seen+="$file"$'\n'
            if [[ -r "$file" ]]; then
                DOCTOR_LOADED+=("$file"); next+=("$file")
            else
                DOCTOR_UNREADABLE=$((DOCTOR_UNREADABLE + 1))
            fi
        done
        [[ ${#next[@]} -eq 0 || $depth -eq 6 ]] && break
        level=()
        while IFS= read -r pattern; do
            case "$pattern" in
                /etc/*) pattern="$DOCTOR_ETC/${pattern#/etc/}";;
                /*) ;;
                *) pattern="$root/$pattern";;
            esac
            [[ -d "$pattern" ]] && pattern="${pattern%/}/*"
            dir=$(dirname -- "$pattern")
            if [[ "$dir" != *[*?[]* && "$(path_state "$dir")" == "unknown" ]] || [[ -d "$dir" && ! ( -r "$dir" && -x "$dir" ) ]]; then
                DOCTOR_UNREADABLE=$((DOCTOR_UNREADABLE + 1))
                continue
            fi
            while IFS= read -r file; do
                [[ -f "$file" || ( -e "$file" && ! -r "$file" ) ]] && level+=("$file")
            done < <(compgen -G "$pattern" || true)
        done < <(doctor_include_patterns "$server" "${next[@]}")
        [[ ${#level[@]} -eq 0 ]] && break
    done
    return 0
}

# Prints one line per site block that serves the domain, fields split by SEP:
# file, exact (1) or wildcard (0) name, TLS (1/0), has an include (1/0), certificate,
# key, PHP-FPM address as unix:<path>, tcp:<host>:<port> or raw:<text>.
doctor_blocks() {
    local server="$1" domain="$2"; shift 2
    awk -v server="$server" -v domain="$domain" -v SEP="$SEP" '
        function unquote(s) { gsub(/^[ \t"'\'']+|["'\'' \t\r]+$/, "", s); return s }
        function reset() { inb = 0; exact = 0; wild = 0; tls = 0; inc = 0; cert = ""; key = ""; fpm = "" }
        function flush() {
            if (inb && (exact || wild))
                print cur SEP (exact ? 1 : 0) SEP (tls ? 1 : 0) SEP (inc ? 1 : 0) SEP cert SEP key SEP fpm
            reset()
        }
        function name(h,   suffix) {
            h = tolower(unquote(h)); sub(/^[a-z]+:\/\//, "", h); sub(/:[0-9]+$/, "", h)
            if (h == domain) { exact = 1; return }
            if (h ~ /^\*?\../) {
                suffix = h; sub(/^\*/, "", suffix)
                if (h !~ /^\*/ && domain == substr(h, 2)) { exact = 1; return }
                if (length(domain) > length(suffix) && substr(domain, length(domain) - length(suffix) + 1) == suffix) wild = 1
            }
        }
        function address(a) {
            a = unquote(a)
            if (a ~ /^unix\//) sub(/^unix\//, "unix:", a)
            if (a ~ /^unix:/) { sub(/:$/, "", a); return (a ~ /\$/ ? "raw:" a : a) }
            if (a ~ /^([A-Za-z0-9.-]+|\[[0-9a-fA-F:]+\]):[0-9]+$/) return "tcp:" a
            return "raw:" a
        }
        function first(old, new) { return old == "" ? new : old }

        function apache(line,   word, rest) {
            sub(/^[ \t]+/, "", line); sub(/^#.*/, "", line)
            word = line; sub(/[ \t].*/, "", word); word = tolower(word)
            rest = line; if (!sub(/^[^ \t]+[ \t]+/, "", rest)) rest = ""
            if (word ~ /^<virtualhost/) { reset(); inb = 1; return }
            if (word ~ /^<\/virtualhost/) { flush(); return }
            if (!inb) return
            if (word == "servername" || word == "serveralias") { n = split(rest, w, /[ \t]+/); for (i = 1; i <= n; i++) name(w[i]) }
            else if (word == "sslengine") { if (tolower(unquote(rest)) == "on") tls = 1 }
            else if (word == "sslcertificatefile") cert = first(cert, unquote(rest))
            else if (word == "sslcertificatekeyfile") key = first(key, unquote(rest))
            else if (word ~ /^include(optional)?$/ || word == "use") inc = 1
            else if (match(line, /unix:[^|"'\'' \t]+/)) fpm = first(fpm, address(substr(line, RSTART, RLENGTH)))
            else if (match(line, /fcgi:\/\/[^\/"'\'' \t]+/)) fpm = first(fpm, address(substr(line, RSTART + 7, RLENGTH - 7)))
        }

        # nginx is read by statement, not by line: server_name may span lines, a block may fit in one.
        function statement(s, end) {
            n = split(s, w, /[ \t]+/); i = (n && w[1] == "") ? 2 : 1
            if (n && w[n] == "") n--
            if (end == "{") { depth++; if (!inb && w[i] == "server" && i == n) { reset(); inb = depth }; return }
            if (end == "}") { if (inb && depth == inb) flush(); depth--; return }
            if (!inb) return
            if (w[i] == "server_name") { for (j = i + 1; j <= n; j++) name(w[j]) }
            else if (w[i] == "listen") { for (j = i + 1; j <= n; j++) if (w[j] == "ssl" || w[j] == "quic") tls = 1 }
            else if (w[i] == "ssl" && w[i + 1] == "on") tls = 1
            else if (w[i] == "ssl_certificate") cert = first(cert, unquote(w[i + 1]))
            else if (w[i] == "ssl_certificate_key") key = first(key, unquote(w[i + 1]))
            else if (w[i] == "fastcgi_pass") fpm = first(fpm, address(w[i + 1]))
            else if (w[i] == "include") inc = 1
        }
        # Left to right, so a quote that closes one string never pairs with the next: braces,
        # semicolons and # are text inside quotes, and an unquoted # starts a comment.
        function nginx_text(line,   out, q) {
            out = ""
            while (match(line, /"[^"]*"|#/)) {
                q = substr(line, RSTART, RLENGTH); out = out substr(line, 1, RSTART - 1)
                line = substr(line, RSTART + RLENGTH)
                if (q == "#") { if (out == "" || out ~ /[ \t;{}]$/) return out }
                else gsub(/[;{}#]/, "_", q)
                out = out q
            }
            return out line
        }
        function nginx(line,   q) {
            gsub(/\$\{[^}]*\}/, "$v", line)
            line = nginx_text(line)
            buf = buf " " line
            while (match(buf, /[;{}]/)) {
                q = substr(buf, RSTART, 1); line = substr(buf, 1, RSTART - 1); buf = substr(buf, RSTART + 1)
                statement(line, q)
            }
        }

        function caddy(line,   open) {
            sub(/(^|[ \t])#.*/, "", line); gsub(/^[ \t]+|[ \t\r]+$/, "", line)
            if (line == "") return
            if (line == "}") { depth--; if (depth <= 0) { depth = 0; flush() } return }
            open = (line ~ /(^|[ \t])\{$/); if (open) sub(/[ \t]*\{$/, "", line)
            if (depth == 0 && !inb) {
                if (open) depth = 1
                if (line == "" || line ~ /^(\(|import[ \t])/) return
                reset(); inb = 1; n = split(line, w, /[, \t]+/); for (i = 1; i <= n; i++) name(w[i])
                return
            }
            if (open) depth++
            n = split(line, w, /[ \t]+/)
            if (w[1] == "tls" && n == 3) { tls = 1; cert = first(cert, unquote(w[2])); key = first(key, unquote(w[3])) }
            else if (w[1] == "php_fastcgi" && n > 1) fpm = first(fpm, address(w[n]))
            else if (w[1] == "import") inc = 1
        }

        FNR == 1 { flush(); cur = FILENAME; depth = 0; buf = "" }
        { if (server == "apache") apache($0); else if (server == "nginx") nginx($0); else caddy($0) }
        END { flush() }
    ' "$@" 2>/dev/null || true
}

# Reads one server. Sets DR_RANK (0 no config here, 1 domain absent, 2 could not tell,
# 3 vhost found but not known to be loaded, 4 loaded) and the DR_* facts of the vhost.
doctor_scan() {
    local server="$1" domain="$2"
    local root main="" file candidate line lines="" exact files=()
    DR_RANK=0; DR_FILE=""; DR_LOADED="no"; DR_TLS=0; DR_INC=0; DR_CERT=""; DR_KEY=""; DR_FPM=""; DR_ROOT=""

    case "$server" in
        nginx)  set -- "$DOCTOR_ETC/nginx/nginx.conf";;
        apache) set -- "$DOCTOR_ETC/httpd/conf/httpd.conf" "$DOCTOR_ETC/apache2/apache2.conf";;
        caddy)  set -- "$DOCTOR_ETC/caddy/Caddyfile";;
    esac
    for candidate in "$@"; do
        if [[ "$(path_state "$candidate")" != "missing" ]]; then main="$candidate"; break; fi
    done
    [[ -z "$main" ]] && return 0
    root=$(dirname -- "$main"); [[ "$root" == */httpd/conf ]] && root=$(dirname -- "$root")
    DR_ROOT="$root"

    doctor_loaded_files "$server" "$main" "$root"
    if [[ ${#DOCTOR_LOADED[@]} -gt 0 ]]; then
        lines=$(doctor_blocks "$server" "$domain" "${DOCTOR_LOADED[@]}")
    fi
    if [[ -n "$lines" ]]; then
        DR_RANK=4; DR_LOADED="yes"
    else
        [[ $DOCTOR_UNREADABLE -gt 0 ]] && DR_LOADED="unknown"
        for file in "$root"/conf.d/* "$root"/conf/extra/* "$root"/sites-available/*; do
            [[ -f "$file" && -r "$file" ]] && files+=("$file")
        done
        [[ ${#files[@]} -gt 0 ]] && lines=$(doctor_blocks "$server" "$domain" "${files[@]}")
        if [[ -n "$lines" ]]; then DR_RANK=3
        elif [[ "$DR_LOADED" == "unknown" ]]; then DR_RANK=2
        else DR_RANK=1; fi
    fi
    [[ -z "$lines" ]] && return 0

    # A block naming the domain wins over a wildcard one; the redirect and the TLS block of one
    # site are read together, each fact from the first block that states it.
    exact=0
    while IFS="$SEP" read -r _ line _; do [[ "$line" == 1 ]] && exact=1; done <<<"$lines"
    local f_file f_exact f_tls f_inc f_cert f_key f_fpm
    while IFS="$SEP" read -r f_file f_exact f_tls f_inc f_cert f_key f_fpm; do
        [[ "$f_exact" == "$exact" ]] || continue
        [[ -z "$DR_FILE" ]] && DR_FILE="$f_file"
        [[ "$f_tls" == 1 ]] && DR_TLS=1
        [[ "$f_inc" == 1 ]] && DR_INC=1
        [[ -z "$DR_CERT" && -n "$f_cert" ]] && { DR_CERT="$f_cert"; DR_KEY="$f_key"; }
        [[ -z "$DR_FPM" ]] && DR_FPM="$f_fpm"
    done <<<"$lines"
    return 0
}

json_escape() {
    local s="$1"
    s="${s//\\/\\\\}"; s="${s//\"/\\\"}"
    printf '%s' "$s" | tr '\000-\037' ' '
}

# Records one result: name, status (ok, warn, skip, fail, unmeasured), detail.
doctor_result() {
    DOCTOR_JSON+="${DOCTOR_JSON:+,}"$'\n'"    { \"name\": \"$1\", \"status\": \"$2\", \"detail\": \"$(json_escape "$3")\" }"
    case "$2" in
        ok)         print_success "$1: $3";;
        warn)       print_warning "$1: $3";;
        skip)       print_status "$1: not applicable, $3";;
        fail)       DOCTOR_FAILED=true; print_error "$1: $3";;
        unmeasured) DOCTOR_UNMEASURED=true; print_warning "$1: not measured, $3";;
    esac
}

doctor_certificate() {
    local cert="$1" domain="$2" until match
    case "$(path_state "$cert")" in
        missing) doctor_result certificate fail "$cert does not exist"; return 0;;
        unknown) doctor_result certificate unmeasured "$cert is in a directory this user cannot read"; return 0;;
    esac
    if [[ ! -r "$cert" ]]; then
        doctor_result certificate unmeasured "this user cannot read $cert"; return 0
    fi
    if ! command -v openssl &>/dev/null; then
        doctor_result certificate unmeasured "openssl is not installed"; return 0
    fi
    if ! until=$(openssl x509 -in "$cert" -noout -enddate 2>/dev/null); then
        doctor_result certificate fail "$cert is not a readable PEM certificate"; return 0
    fi
    until="${until#notAfter=}"
    if ! openssl x509 -in "$cert" -noout -checkend 0 &>/dev/null; then
        doctor_result certificate fail "$cert expired on $until"
    elif ! openssl x509 -in "$cert" -noout -checkend 2592000 &>/dev/null; then
        doctor_result certificate warn "$cert expires in less than 30 days, on $until"
    else
        doctor_result certificate ok "$cert is valid until $until"
    fi
    # openssl reports the verdict in words; its exit code is 0 either way on older versions.
    match=$(openssl x509 -in "$cert" -noout -checkhost "$domain" 2>/dev/null || true)
    case "$match" in
        *"does match"*)     doctor_result certificate-domain ok "the certificate covers $domain";;
        *"does NOT match"*) doctor_result certificate-domain fail "$cert does not cover $domain";;
        *)                  doctor_result certificate-domain unmeasured "this openssl cannot check a host name";;
    esac
}

doctor_key() {
    case "$(path_state "$1")" in
        exists)  doctor_result certificate-key ok "$1 exists";;
        missing) doctor_result certificate-key fail "$1 does not exist";;
        *)       doctor_result certificate-key unmeasured "$1 is in a directory this user cannot read";;
    esac
}

doctor_hosts() {
    local domain="$1" address
    if [[ ! -r "$HOSTS_FILE" ]]; then
        doctor_result hosts unmeasured "this user cannot read $HOSTS_FILE"; return 0
    fi
    # First match wins, as in the resolver. The name may be anywhere in the line, an alias included.
    address=$(awk -v d="$domain" '{ sub(/#.*/, ""); for (i = 2; i <= NF; i++) if (tolower($i) == d && !found) { found = 1; print $1 } }' "$HOSTS_FILE")
    case "$address" in
        127.*|::1) doctor_result hosts ok "$domain points to $address in $HOSTS_FILE";;
        "")        doctor_result hosts fail "$HOSTS_FILE has no line for $domain";;
        *)         doctor_result hosts fail "$HOSTS_FILE points $domain to $address, not to this machine";;
    esac
}

doctor_fpm() {
    local fpm="$1" host port
    case "$fpm" in
        unix:*)
            fpm="${fpm#unix:}"
            case "$(path_state "$fpm")" in
                missing) doctor_result php-fpm fail "socket $fpm does not exist: PHP-FPM is stopped or runs another version";;
                unknown) doctor_result php-fpm unmeasured "$fpm is in a directory this user cannot read";;
                *)  if [[ -S "$fpm" ]]; then doctor_result php-fpm ok "socket $fpm exists"
                    else doctor_result php-fpm fail "$fpm is not a socket"; fi;;
            esac;;
        tcp:127.*|tcp:localhost:*|"tcp:[::1]:"*)
            fpm="${fpm#tcp:}"; port="${fpm##*:}"; host="${fpm%:*}"; host="${host#[}"; host="${host%]}"
            if (exec 3<>"/dev/tcp/$host/$port") 2>/dev/null; then doctor_result php-fpm ok "$fpm accepts connections"
            else doctor_result php-fpm fail "nothing listens on $fpm"; fi;;
        *) doctor_result php-fpm unmeasured "the vhost names '${fpm#*:}', which is not a local socket or port";;
    esac
}

cmd_doctor() {
    local domain="" web_server="" arg
    local usage="Usage: wp-env-setup.sh doctor --domain=example.local.com [--web-server=nginx|apache|caddy] [--json]"
    for arg in "$@"; do
        case $arg in
            --domain=*) domain="${arg#*=}";;
            --web-server=*) web_server="${arg#*=}"; validate_web_server "$web_server";;
            "") ;;
            *) print_error "Unknown option '$arg'. $usage"; exit 1;;
        esac
    done
    [[ -z "$domain" ]] && { print_error "$usage"; exit 1; }
    validate_domain "$domain"

    # Without --web-server, the server that knows most about the domain is the one reported.
    local server best="" best_rank=0
    if [[ -z "$web_server" ]]; then
        for server in nginx apache caddy; do
            doctor_scan "$server" "$domain"
            if [[ $DR_RANK -gt $best_rank ]]; then best="$server"; best_rank=$DR_RANK; fi
        done
    else
        best="$web_server"
    fi
    DR_RANK=0; DR_FILE=""; DR_LOADED="no"; DR_TLS=0; DR_INC=0; DR_CERT=""; DR_KEY=""; DR_FPM=""; DR_ROOT=""
    [[ -n "$best" ]] && doctor_scan "$best" "$domain"

    DOCTOR_JSON=""; DOCTOR_FAILED=false; DOCTOR_UNMEASURED=false

    case "$DR_RANK" in
        0) doctor_result vhost unmeasured "no ${best:-web server} configuration under $DOCTOR_ETC";;
        1) doctor_result vhost fail "no $best vhost names $domain";;
        2) doctor_result vhost unmeasured "no readable $best file names $domain, and $DOCTOR_UNREADABLE could not be read";;
        *) doctor_result vhost ok "$DR_FILE serves $domain ($best)"
           case "$DR_LOADED" in
               yes)     doctor_result vhost-enabled ok "$best loads it";;
               unknown) doctor_result vhost-enabled unmeasured "part of the $best configuration cannot be read by this user";;
               *)       doctor_result vhost-enabled fail "no include in the $best configuration loads $DR_FILE";;
           esac;;
    esac

    # The certificate that matters is the one the vhost names. With no vhost to read there is
    # nothing to hold a missing file against, so the paths ssl-generate writes are not guessed at.
    if [[ -n "$DR_CERT" ]]; then
        local cert="$DR_CERT" key="$DR_KEY"
        [[ "$cert" == /* ]] || cert="$DR_ROOT/$cert"
        [[ -z "$key" || "$key" == /* ]] || key="$DR_ROOT/$key"
        if [[ "$cert" == *'$'* ]]; then
            doctor_result certificate unmeasured "the vhost builds the path from a variable: $cert"
        else
            doctor_certificate "$cert" "$domain"
        fi
        if [[ -z "$key" ]]; then doctor_result certificate-key skip "the vhost names no separate key file"
        elif [[ "$key" == *'$'* ]]; then doctor_result certificate-key unmeasured "the vhost builds the path from a variable: $key"
        else doctor_key "$key"; fi
    elif [[ -z "$DR_FILE" ]]; then
        doctor_result certificate skip "there is no vhost to read its path from"
        doctor_result certificate-key skip "there is no vhost to read its path from"
    elif [[ "$DR_TLS" == 1 ]]; then
        doctor_result certificate unmeasured "the vhost uses TLS but its certificate is named in another file"
        doctor_result certificate-key unmeasured "the vhost uses TLS but its key is named in another file"
    else
        doctor_result certificate skip "the vhost names no certificate file"
        doctor_result certificate-key skip "the vhost names no key file"
    fi

    doctor_hosts "$domain"

    if [[ -z "$DR_FILE" ]]; then doctor_result php-fpm skip "there is no vhost to read its address from"
    elif [[ -n "$DR_FPM" ]]; then doctor_fpm "$DR_FPM"
    elif [[ "$DR_INC" == 1 ]]; then doctor_result php-fpm unmeasured "the vhost includes other files, which may name it"
    else doctor_result php-fpm skip "the vhost names no PHP-FPM address"; fi

    if [[ "$JSON_OUTPUT" == "true" ]]; then
        printf '{\n  "domain": "%s",\n  "web_server": "%s",\n  "checks": [%s\n  ]\n}\n' "$domain" "$best" "$DOCTOR_JSON"
    fi
    [[ "$DOCTOR_FAILED" == "true" ]] && exit 1
    [[ "$DOCTOR_UNMEASURED" == "true" ]] && exit 2
    exit 0
}

##############################################################################
# Main dispatcher
##############################################################################

show_usage() {
    cat <<EOF
wp-env-setup.sh v$VERSION — System-level operations for WordPress local development

Usage: wp-env-setup.sh <command> [options]

Commands (no sudo):
  detect                Detect available tools, output JSON
  php-list              List available PHP versions
  doctor                Say why a local site does not open: vhost, certificate,
                        hosts entry, PHP-FPM (--domain=, [--web-server=])

Commands (requires sudo):
  native-setup          Install vhost + SSL + hosts entry
  native-remove         Remove vhost, SSL cert, hosts entry
  vhost-install         Install a generated vhost config with correct mode,
                        owner, and SELinux context (restorecon)
  permissions           Set WordPress file/folder permissions
  php-install           Install PHP version
  ssl-generate          Generate an SSL certificate, with mkcert when its CA exists
                        and self-signed otherwise
  hosts-add             Add /etc/hosts entry
  hosts-remove          Remove /etc/hosts entry
  service-reload        Reload web server

Global options:
  --json                Machine-readable JSON output

EOF
}

main() {
    # Parse global flags
    local args=()
    for arg in "$@"; do
        case $arg in
            --json) JSON_OUTPUT=true;;
            *) args+=("$arg");;
        esac
    done

    [[ ${#args[@]} -eq 0 ]] && { show_usage; exit 1; }

    local cmd="${args[0]}"
    local remaining=("${args[@]:1}")

    case "$cmd" in
        detect)         cmd_detect "${remaining[@]:-}";;
        php-list)       cmd_php_list "${remaining[@]:-}";;
        doctor)         cmd_doctor "${remaining[@]:-}";;
        ssl-generate)   cmd_ssl_generate "${remaining[@]}";;
        hosts-add)      cmd_hosts_add "${remaining[@]}";;
        hosts-remove)   cmd_hosts_remove "${remaining[@]}";;
        permissions)    cmd_permissions "${remaining[@]}";;
        php-install)    cmd_php_install "${remaining[@]}";;
        service-reload) cmd_service_reload "${remaining[@]}";;
        native-setup)   cmd_native_setup "${remaining[@]}";;
        native-remove)  cmd_native_remove "${remaining[@]}";;
        vhost-install)  cmd_vhost_install "${remaining[@]}";;
        -h|--help|help) show_usage;;
        *)              print_error "Unknown command: $cmd"; show_usage; exit 1;;
    esac
}

main "$@"
