#!/usr/bin/env bash
# =============================================================================
# Private PKI + HTTPS Website Setup
# OpenSSL + BIND9 + Apache2 for Ubuntu 22.04 / 24.04
#
# Chain: Root CA -> Sub CA -> Website certificate
#
# Usage:
#   chmod +x script.sh
#   ./script.sh
#
# Optional:
#   DOMAIN=www.example.in ./script.sh
#   SERVER_IP=192.168.1.11 DOMAIN=www.example.in ./script.sh
#   FORCE=yes ./script.sh
#
# Features:
#   - Timestamped progress logs
#   - Visible APT update and installation output
#   - Private Root CA + Subordinate CA
#   - Website certificate with SAN
#   - BIND9 DNS setup
#   - Apache HTTP to HTTPS redirect
#   - Windows Root CA import helper
#   - Certificate and HTTPS validation
# =============================================================================

set -Eeuo pipefail

trap 'echo -e "\n\033[1;31m[ERROR]\033[0m Script failed at line $LINENO. Command: $BASH_COMMAND" >&2' ERR

# =============================================================================
# COLORS / LOGGING
# =============================================================================

BLUE="\033[1;34m"
GREEN="\033[1;32m"
RED="\033[1;31m"
YELLOW="\033[1;33m"
CYAN="\033[1;36m"
RESET="\033[0m"

TOTAL_STEPS=8
CURRENT_STEP=0
FAILED=0

timestamp() {
    date '+%H:%M:%S'
}

log() {
    echo -e "\n${BLUE}[$(timestamp)] ==> $*${RESET}"
}

ok() {
    echo -e "${GREEN}[$(timestamp)] [OK] $*${RESET}"
}

warn() {
    echo -e "${YELLOW}[$(timestamp)] [WARN] $*${RESET}"
}

bad() {
    echo -e "${RED}[$(timestamp)] [FAIL] $*${RESET}"
    FAILED=1
}

step() {
    CURRENT_STEP=$((CURRENT_STEP + 1))
    echo
    echo -e "${CYAN}"
    echo "================================================================"
    echo " STEP $CURRENT_STEP/$TOTAL_STEPS : $*"
    echo "================================================================"
    echo -e "${RESET}"
}

# =============================================================================
# QUESTIONS
# =============================================================================

detect_ip() {
    local ip

    ip="$(ip -4 route get 1.1.1.1 2>/dev/null |
        awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}' || true)"

    if [[ -z "$ip" ]]; then
        ip="$(ip -o -4 addr show scope global 2>/dev/null |
            awk '$2 !~ /^(docker|br-|veth|virbr)/ {
                split($4,a,"/");
                print a[1];
                exit
            }' || true)"
    fi

    echo "$ip"
}

valid_ip() {
    local ip="$1"
    local a b c d

    [[ "$ip" =~ ^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$ ]] || return 1

    IFS=. read -r a b c d <<< "$ip"

    (( a <= 255 && b <= 255 && c <= 255 && d <= 255 ))
}

valid_domain() {
    local domain="$1"

    [[ "$domain" =~ ^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}$ ]]
}

html_escape() {
    sed -e 's/\&/\&amp;/g' \
        -e 's/</\&lt;/g' \
        -e 's/>/\&gt;/g'
}

prompt() {
    local __v=""

    printf '%s [%s]: ' "$2" "$3" >&2
    read -r __v || __v=""

    printf -v "$1" '%s' "${__v:-$3}"
}

echo
echo "=============================================================="
echo " Private PKI + HTTPS website setup"
echo "=============================================================="
echo " This script will configure:"
echo "  - Root CA"
echo "  - Subordinate CA"
echo "  - Website SSL certificate"
echo "  - Apache HTTPS"
echo "  - BIND9 DNS (optional)"
echo "  - Windows client trust setup"
echo "=============================================================="

# ---- SERVER IP ---------------------------------------------------------------

if [[ -z "${SERVER_IP:-}" ]]; then
    DEF_IP="$(detect_ip)"

    echo
    echo "1) IP address of THIS Ubuntu VM."
    echo "   Windows should be able to reach this address."

    while true; do
        prompt SERVER_IP "   IP" "$DEF_IP"

        if valid_ip "$SERVER_IP"; then
            break
        fi

        warn "'$SERVER_IP' is not a valid IPv4 address."
        DEF_IP=""
    done
fi

# ---- DOMAIN ------------------------------------------------------------------

if [[ -z "${DOMAIN:-}" ]]; then
    echo
    echo "2) Domain name for the website."

    while true; do
        prompt DOMAIN "   Domain" "www.example.in"
        DOMAIN="${DOMAIN,,}"

        if valid_domain "$DOMAIN"; then
            break
        fi

        warn "'$DOMAIN' is not a valid domain name."
    done
fi

# ---- WEB CONTENT -------------------------------------------------------------

if [[ -z "${WEB_CONTENT:-}" ]]; then

    echo
    echo "3) Web page content"
    echo "   1) Simple page"
    echo "   2) Paste HTML"
    echo "   3) Use existing HTML file"

    prompt CHOICE "   Choose 1, 2 or 3" "1"

    case "$CHOICE" in

        2)
            echo
            echo "Paste HTML below."
            echo "Finish with a line containing only END."

            WEB_CONTENT=""

            while IFS= read -r line; do
                [[ "$line" == "END" ]] && break
                WEB_CONTENT+="$line"$'\n'
            done

            if [[ -z "${WEB_CONTENT//[[:space:]]/}" ]]; then
                warn "No HTML entered. Using simple page."
                CHOICE=1
            fi
            ;;

        3)
            while true; do
                prompt HTML_PATH "   HTML file path" "index.html"
                HTML_PATH="${HTML_PATH/#\~/$HOME}"

                if [[ -f "$HTML_PATH" ]]; then
                    WEB_CONTENT="$(cat "$HTML_PATH")"
                    break
                fi

                warn "File '$HTML_PATH' not found."
            done
            ;;

        *)
            CHOICE=1
            ;;
    esac

    if [[ "${CHOICE:-1}" == "1" ]]; then
        prompt PAGE_TITLE "   Heading" "Welcome to ${DOMAIN}"
        prompt PAGE_TEXT "   Message" "Served over HTTPS by Apache with a private PKI."

        T="$(printf '%s' "$PAGE_TITLE" | html_escape)"
        M="$(printf '%s' "$PAGE_TEXT" | html_escape)"

        WEB_CONTENT="<!DOCTYPE html>
<html>
<head>
<meta charset=\"utf-8\">
<title>${T}</title>
</head>
<body>
<h1>${T}</h1>
<p>${M}</p>
</body>
</html>"
    fi
fi

# =============================================================================
# CONFIRM
# =============================================================================

echo
echo "--------------------------------------------------------------"
echo " IP       : $SERVER_IP"
echo " Domain   : $DOMAIN"
echo " Web page : $(printf '%s' "$WEB_CONTENT" | wc -l) line(s)"
echo "--------------------------------------------------------------"

printf '%s\n' "$WEB_CONTENT" | head -3 | cut -c1-90 | sed 's/^/   /'

if [[ "${ASSUME_YES:-no}" != "yes" ]]; then
    printf '\nContinue? [Y/n]: '
    read -r GO || GO="y"

    [[ "${GO:-y}" =~ ^[Nn] ]] && {
        echo "Cancelled."
        exit 0
    }
fi

# =============================================================================
# CONFIGURATION
# =============================================================================

C="${C:-IN}"
ST="${ST:-MH}"
L="${L:-Pune}"
O="${O:-CDAC}"
OU="${OU:-ACTS}"
EMAIL="${EMAIL:-}"

ROOT_CN="${ROOT_CN:-rootCA11}"
SUB_CN="${SUB_CN:-subCA11}"

WORK_DIR="${WORK_DIR:-}"
KEY_BITS="${KEY_BITS:-2048}"

ROOT_DAYS="${ROOT_DAYS:-3650}"
SUB_DAYS="${SUB_DAYS:-1825}"
SITE_DAYS="${SITE_DAYS:-365}"

INSTALL_DNS="${INSTALL_DNS:-yes}"
DNS_FORWARDER="${DNS_FORWARDER:-8.8.8.8}"

INSTALL_SSH="${INSTALL_SSH:-yes}"
ADD_LOCAL_HOSTS="${ADD_LOCAL_HOSTS:-yes}"

FORCE="${FORCE:-no}"

# =============================================================================
# SANITY CHECKS
# =============================================================================

[[ -n "$SERVER_IP" ]] || {
    echo "SERVER_IP is empty."
    exit 1
}

valid_ip "$SERVER_IP" || {
    echo "Invalid IPv4 address: $SERVER_IP"
    exit 1
}

valid_domain "$DOMAIN" || {
    echo "Invalid domain: $DOMAIN"
    exit 1
}

IFACE="$(ip -o -4 addr show 2>/dev/null |
    awk -v ip="$SERVER_IP" '{split($4,a,"/"); if(a[1]==ip){print $2; exit}}' || true)"

if [[ "$IFACE" =~ ^(docker|br-|veth|virbr) ]] &&
    [[ "${ALLOW_ANY_IP:-no}" != "yes" ]]; then

    echo "SERVER_IP belongs to virtual interface '$IFACE'."
    echo "Select your real LAN IP."
    exit 1
fi

[[ -z "$IFACE" ]] && warn "$SERVER_IP is not assigned to a local interface."

SUDO=""
[[ $EUID -ne 0 ]] && SUDO="sudo"

if [[ -z "$WORK_DIR" ]]; then
    U="${SUDO_USER:-$(id -un)}"
    WORK_DIR="$(getent passwd "$U" | cut -d: -f6)/pKI"
fi

[[ -n "$SUDO" ]] && {
    sudo -v || {
        echo "sudo is required."
        exit 1
    }
}

# =============================================================================
# DERIVE NAMES
# =============================================================================

if [[ "$DOMAIN" == *.*.* ]]; then
    ZONE="${DOMAIN#*.}"
    HOST_LABEL="${DOMAIN%%.*}"
else
    ZONE="$DOMAIN"
    HOST_LABEL="@"
fi

ALIAS=""
[[ "$HOST_LABEL" == "www" ]] && ALIAS="$ZONE"

SHORT="${ZONE%%.*}"

SSL_DIR="/etc/ssl/$SHORT"
WEB_ROOT="/var/www/$DOMAIN"
CLIENT_DIR="$WORK_DIR/client"

ROOT_DIR="$WORK_DIR/rootca"
SUB_DIR="$WORK_DIR/subca"
WEB_DIR="$WORK_DIR/web"

ROOT_KEY="$ROOT_DIR/private/$ROOT_CN.key"
ROOT_CRT="$ROOT_DIR/certs/$ROOT_CN.crt"

SUB_KEY="$SUB_DIR/private/$SUB_CN.key"
SUB_CRT="$SUB_DIR/certs/$SUB_CN.crt"
SUB_CSR="$SUB_DIR/csr/$SUB_CN.csr"

SITE_KEY="$WEB_DIR/private/$SHORT.key"
SITE_CRT="$WEB_DIR/certs/$SHORT.crt"
SITE_CSR="$WEB_DIR/csr/$SHORT.csr"

FULLCHAIN="$WEB_DIR/certs/fullchain.crt"

subj() {
    local s="/C=$C/ST=$ST/L=$L/O=$O/OU=$OU/CN=$1"

    if [[ -n "$EMAIL" ]]; then
        s+="/emailAddress=$EMAIL"
    fi

    echo "$s"
}

echo
echo "Domain      : $DOMAIN"
echo "Zone        : $ZONE"
echo "Server IP   : $SERVER_IP"
echo "Work folder : $WORK_DIR"

# =============================================================================
# STEP 0: PACKAGE INSTALLATION
# =============================================================================

step "Installing packages"

export DEBIAN_FRONTEND=noninteractive

PKGS=(openssl apache2 curl ca-certificates)

[[ "$INSTALL_DNS" == "yes" ]] && PKGS+=(bind9 dnsutils)
[[ "$INSTALL_SSH" == "yes" ]] && PKGS+=(openssh-server)

APT=(apt-get -o DPkg::Lock::Timeout=900)

echo
echo "Packages to install:"
printf '  - %s\n' "${PKGS[@]}"

log "Updating package repositories"

$SUDO "${APT[@]}" update

ok "Repository update completed"

log "Installing packages"

$SUDO "${APT[@]}" install \
    -y \
    -o Dpkg::Progress-Fancy=1 \
    "${PKGS[@]}"

log "Verifying packages"

for pkg in "${PKGS[@]}"; do
    if dpkg -s "$pkg" >/dev/null 2>&1; then
        ok "$pkg installed"
    else
        bad "$pkg installation failed"
    fi
done

ok "Package installation completed"

# =============================================================================
# STEP 1: DIRECTORY STRUCTURE
# =============================================================================

step "Creating PKI directories"

for d in rootca subca web; do
    mkdir -p "$WORK_DIR/$d"/{certs,csr,private}
done

mkdir -p "$CLIENT_DIR"

chmod 700 \
    "$ROOT_DIR/private" \
    "$SUB_DIR/private" \
    "$WEB_DIR/private"

ok "PKI directory structure created"

# =============================================================================
# STEP 2: ROOT CA
# =============================================================================

step "Generating Root CA"

if [[ ! -f "$ROOT_CRT" || "$FORCE" == "yes" ]]; then

    log "Generating Root CA private key"

    openssl genrsa -out "$ROOT_KEY" "$KEY_BITS" 2>/dev/null
    chmod 600 "$ROOT_KEY"

    log "Generating self-signed Root CA certificate"

    openssl req -x509 -new -nodes \
        -key "$ROOT_KEY" \
        -sha256 \
        -days "$ROOT_DAYS" \
        -subj "$(subj "$ROOT_CN")" \
        -addext "basicConstraints=critical,CA:TRUE" \
        -addext "keyUsage=critical,keyCertSign,cRLSign" \
        -addext "subjectKeyIdentifier=hash" \
        -out "$ROOT_CRT"

    ok "Root CA created: $ROOT_CRT"

    FORCE_SUB=yes

else
    ok "Root CA already exists. Reusing."
fi

# =============================================================================
# STEP 3: SUB CA
# =============================================================================

step "Generating Subordinate CA"

if [[ ! -f "$SUB_CRT" || "$FORCE" == "yes" || "${FORCE_SUB:-no}" == "yes" ]]; then

    log "Generating Sub CA private key"

    openssl genrsa -out "$SUB_KEY" "$KEY_BITS" 2>/dev/null
    chmod 600 "$SUB_KEY"

    log "Generating Sub CA CSR"

    openssl req -new \
        -key "$SUB_KEY" \
        -subj "$(subj "$SUB_CN")" \
        -out "$SUB_CSR"

    cat > "$SUB_DIR/subca_ext.cnf" <<EOF
basicConstraints=critical,CA:TRUE,pathlen:0
keyUsage=critical,keyCertSign,cRLSign
subjectKeyIdentifier=hash
authorityKeyIdentifier=keyid,issuer
EOF

    log "Signing Sub CA with Root CA"

    openssl x509 -req \
        -in "$SUB_CSR" \
        -CA "$ROOT_CRT" \
        -CAkey "$ROOT_KEY" \
        -CAcreateserial \
        -out "$SUB_CRT" \
        -days "$SUB_DAYS" \
        -sha256 \
        -extfile "$SUB_DIR/subca_ext.cnf"

    ok "Sub CA created: $SUB_CRT"

    FORCE_SITE=yes

else
    ok "Sub CA already exists. Reusing."
fi

# =============================================================================
# STEP 4: WEBSITE CERTIFICATE
# =============================================================================

step "Generating website certificate"

if [[ -f "$SITE_CRT" ]]; then

    SAN="$(openssl x509 -in "$SITE_CRT" -noout -ext subjectAltName 2>/dev/null || true)"

    if ! grep -q "DNS:$DOMAIN" <<< "$SAN" ||
       ! grep -q "IP Address:$SERVER_IP" <<< "$SAN"; then

        warn "Existing certificate does not match domain/IP."
        FORCE_SITE=yes
    fi
fi

if [[ ! -f "$SITE_CRT" || "$FORCE" == "yes" || "${FORCE_SITE:-no}" == "yes" ]]; then

    log "Generating website private key"

    openssl genrsa -out "$SITE_KEY" "$KEY_BITS" 2>/dev/null
    chmod 600 "$SITE_KEY"

    log "Generating website CSR"

    openssl req -new \
        -key "$SITE_KEY" \
        -subj "$(subj "$DOMAIN")" \
        -out "$SITE_CSR"

    {
        echo "basicConstraints=critical,CA:FALSE"
        echo "keyUsage=critical,digitalSignature,keyEncipherment"
        echo "extendedKeyUsage=serverAuth"
        echo "subjectKeyIdentifier=hash"
        echo "authorityKeyIdentifier=keyid,issuer"
        echo "subjectAltName=@alt_names"
        echo
        echo "[alt_names]"
        echo "DNS.1=$DOMAIN"

        n=2
        [[ -n "$ALIAS" ]] && {
            echo "DNS.$n=$ALIAS"
            n=$((n+1))
        }

        echo "IP.1=$SERVER_IP"
    } > "$WEB_DIR/server_ext.cnf"

    log "Signing website certificate with Sub CA"

    openssl x509 -req \
        -in "$SITE_CSR" \
        -CA "$SUB_CRT" \
        -CAkey "$SUB_KEY" \
        -CAcreateserial \
        -out "$SITE_CRT" \
        -days "$SITE_DAYS" \
        -sha256 \
        -extfile "$WEB_DIR/server_ext.cnf"

    ok "Website certificate created: $SITE_CRT"

else
    ok "Website certificate already exists. Reusing."
fi

log "Building certificate chain"

cat "$SITE_CRT" "$SUB_CRT" > "$FULLCHAIN"

ok "Full chain created: $FULLCHAIN"

if openssl verify \
    -CAfile "$ROOT_CRT" \
    -untrusted "$SUB_CRT" \
    "$SITE_CRT"; then

    ok "Certificate chain verified"

else
    bad "Certificate chain verification failed"
fi

# =============================================================================
# STEP 5: DNS
# =============================================================================

step "Configuring DNS"

if [[ "$INSTALL_DNS" == "yes" ]]; then

    ZONE_FILE="/etc/bind/db.$ZONE"

    $SUDO mkdir -p "$(dirname "$ZONE_FILE")"
    $SUDO touch /etc/bind/named.conf.local

    log "Configuring BIND9 zone: $ZONE"

    if ! grep -q "zone \"$ZONE\"" /etc/bind/named.conf.local; then

        $SUDO tee -a /etc/bind/named.conf.local >/dev/null <<EOF

zone "$ZONE" {
    type master;
    file "$ZONE_FILE";
};
EOF

        ok "Zone declaration added"

    else
        ok "Zone declaration already exists"
    fi

    SERIAL="$(date +%Y%m%d%H)"
    EXTRA_RECORD=""
    if [[ "$HOST_LABEL" != "@" && "$HOST_LABEL" != "ns" ]]; then
        EXTRA_RECORD="$HOST_LABEL  IN  A    $SERVER_IP"
    fi

    $SUDO tee "$ZONE_FILE" >/dev/null <<EOF
\$TTL    604800
@   IN  SOA ns.$ZONE. root.$ZONE. (
            $SERIAL
            604800
            86400
            2419200
            604800 )
;
@    IN  NS   ns.$ZONE.
@    IN  A    $SERVER_IP
ns   IN  A    $SERVER_IP
$EXTRA_RECORD
EOF

    if [[ -f /etc/bind/named.conf.options &&
          ! -f /etc/bind/named.conf.options.orig ]]; then

        $SUDO cp /etc/bind/named.conf.options \
            /etc/bind/named.conf.options.orig
    fi

    $SUDO tee /etc/bind/named.conf.options >/dev/null <<EOF
options {
    directory "/var/cache/bind";
    forwarders { $DNS_FORWARDER; };
    dnssec-validation auto;
    listen-on-v6 { any; };
    allow-query { any; };
};
EOF

    log "Checking BIND configuration"

    $SUDO named-checkconf
    ok "named-checkconf passed"

    $SUDO named-checkzone "$ZONE" "$ZONE_FILE"
    ok "DNS zone validated"

    log "Enabling BIND9 service"

    $SUDO systemctl enable named.service

    ok "BIND9 enabled at boot"

    log "Restarting BIND9"

    $SUDO systemctl restart named.service

    ok "BIND9 restarted successfully"

    sleep 2

    DIG="$(dig @127.0.0.1 "$DOMAIN" +short +time=3 +tries=1 2>/dev/null |
        head -1 || true)"

    if [[ "$DIG" == "$SERVER_IP" ]]; then
        ok "DNS resolution: $DOMAIN -> $DIG"
    else
        bad "DNS returned '${DIG:-nothing}', expected $SERVER_IP"
    fi

else
    log "DNS installation skipped"
fi

# =============================================================================
# STEP 6: APACHE HTTPS
# =============================================================================

step "Configuring Apache HTTPS"

log "Creating SSL and website directories"

$SUDO mkdir -p "$SSL_DIR" "$WEB_ROOT"

$SUDO cp "$FULLCHAIN" "$SSL_DIR/fullchain.crt"
$SUDO cp "$SITE_KEY" "$SSL_DIR/$SHORT.key"

$SUDO chown root:root \
    "$SSL_DIR/fullchain.crt" \
    "$SSL_DIR/$SHORT.key"

$SUDO chmod 644 "$SSL_DIR/fullchain.crt"
$SUDO chmod 600 "$SSL_DIR/$SHORT.key"

ok "Certificate files installed"

log "Writing website content"

printf '%s\n' "$WEB_CONTENT" |
    $SUDO tee "$WEB_ROOT/index.html" >/dev/null

ok "Website created: $WEB_ROOT/index.html"

ALIAS_LINE=""
[[ -n "$ALIAS" ]] && ALIAS_LINE="ServerAlias $ALIAS"

log "Creating Apache virtual host"

$SUDO tee "/etc/apache2/sites-available/$SHORT-ssl.conf" >/dev/null <<EOF
<VirtualHost *:80>
    ServerName $DOMAIN
    $ALIAS_LINE
    Redirect permanent / https://$DOMAIN/
</VirtualHost>

<VirtualHost *:443>
    ServerName $DOMAIN
    $ALIAS_LINE
    DocumentRoot $WEB_ROOT

    SSLEngine on
    SSLProtocol -all +TLSv1.2 +TLSv1.3
    SSLCertificateFile    $SSL_DIR/fullchain.crt
    SSLCertificateKeyFile $SSL_DIR/$SHORT.key

    ErrorLog  \${APACHE_LOG_DIR}/$SHORT-error.log
    CustomLog \${APACHE_LOG_DIR}/$SHORT-access.log combined
</VirtualHost>
EOF

log "Configuring Apache server name"

echo "ServerName $DOMAIN" |
    $SUDO tee /etc/apache2/conf-available/servername.conf >/dev/null

$SUDO a2enconf servername >/dev/null
$SUDO a2enmod ssl rewrite >/dev/null
$SUDO a2ensite "$SHORT-ssl" >/dev/null

# Disable old sites with missing SSL files

log "Checking for broken enabled SSL sites"

for f in /etc/apache2/sites-enabled/*.conf; do

    [[ -e "$f" || -L "$f" ]] || continue

    name="$(basename "$f" .conf)"
    [[ "$name" == "$SHORT-ssl" ]] && continue

    broken=no

    while read -r _ p; do

        p="${p//\"/}"

        if [[ -n "$p" && ! -s "$p" ]]; then
            broken=yes
        fi

    done < <(grep -hE '^[[:space:]]*SSLCertificate(Key)?File' \
        "$f" 2>/dev/null || true)

    if [[ "$broken" == "yes" ]]; then

        $SUDO a2dissite "$name" >/dev/null

        warn "Disabled old site '$name' because its SSL file is missing"
    fi
done

log "Testing Apache configuration"

$SUDO apache2ctl configtest

ok "Apache configuration valid"

log "Enabling Apache service"

$SUDO systemctl enable apache2 >/dev/null
$SUDO systemctl restart apache2

ok "Apache restarted successfully"

# =============================================================================
# FIREWALL
# =============================================================================

log "Checking UFW firewall"

if command -v ufw >/dev/null 2>&1 &&
   $SUDO ufw status 2>/dev/null | grep -q "Status: active"; then

    $SUDO ufw allow 80/tcp >/dev/null
    $SUDO ufw allow 443/tcp >/dev/null

    [[ "$INSTALL_DNS" == "yes" ]] &&
        $SUDO ufw allow 53 >/dev/null

    [[ "$INSTALL_SSH" == "yes" ]] &&
        $SUDO ufw allow 22/tcp >/dev/null

    ok "UFW rules updated"

else
    warn "UFW inactive or not installed. No UFW changes made."
fi

# =============================================================================
# LOCAL HOSTS
# =============================================================================

log "Configuring local hosts entry"

if [[ "$ADD_LOCAL_HOSTS" == "yes" ]] &&
   ! grep -qE "[[:space:]]$DOMAIN([[:space:]]|$)" /etc/hosts; then

    echo "127.0.0.1   $DOMAIN" |
        $SUDO tee -a /etc/hosts >/dev/null

    ok "Local hosts entry added"

else
    ok "Local hosts entry skipped or already present"
fi

# =============================================================================
# STEP 7: WINDOWS CLIENT FILES
# =============================================================================

step "Preparing Windows client files"

cp "$ROOT_CRT" "$CLIENT_DIR/$ROOT_CN.crt"

cat > "$CLIENT_DIR/windows_setup.ps1" <<'EOF'
# Run PowerShell AS ADMINISTRATOR

$ErrorActionPreference = "Stop"

$ip     = "@@IP@@"
$domain = "@@DOMAIN@@"
$crt    = Join-Path $PSScriptRoot "@@ROOT@@.crt"

certutil -addstore -f Root $crt | Out-Null

Write-Host "Root CA imported into Trusted Root Certification Authorities."

$hosts = "$env:SystemRoot\System32\drivers\etc\hosts"

if (-not (Select-String -Path $hosts -Pattern ([regex]::Escape($domain)) -Quiet)) {

    Add-Content -Path $hosts -Value "`r`n$ip   $domain"

    Write-Host "Added hosts entry: $ip $domain"
}

ipconfig /flushdns | Out-Null

Write-Host "Done. Restart browser and open https://$domain"
EOF

sed -i "s|@@IP@@|$SERVER_IP|; s|@@DOMAIN@@|$DOMAIN|; s|@@ROOT@@|$ROOT_CN|" \
    "$CLIENT_DIR/windows_setup.ps1"

ok "Windows client files created"
ok "$CLIENT_DIR/$ROOT_CN.crt"
ok "$CLIENT_DIR/windows_setup.ps1"

# =============================================================================
# STEP 8: TESTS
# =============================================================================

step "Running final tests"

# ---- Key / certificate matching ----------------------------------------------

log "Checking website private key"

A="$(openssl x509 -in "$SITE_CRT" -noout -pubkey |
    openssl md5)"

B="$(openssl pkey -in "$SITE_KEY" -pubout |
    openssl md5)"

if [[ "$A" == "$B" ]]; then
    ok "Private key matches certificate"
else
    bad "Private key does not match certificate"
fi

# ---- HTTPS curl ---------------------------------------------------------------

log "Testing HTTPS with curl"

CODE="$(curl -sS \
    --max-time 10 \
    -o /dev/null \
    -w '%{http_code}' \
    --cacert "$ROOT_CRT" \
    --resolve "$DOMAIN:443:127.0.0.1" \
    "https://$DOMAIN/" 2>&1 || true)"

if [[ "$CODE" == "200" ]]; then
    ok "HTTPS returned HTTP 200"
else
    bad "HTTPS test failed: $CODE"
fi

# ---- OpenSSL verification -----------------------------------------------------

log "Testing TLS certificate verification"

VR="$(echo |
    openssl s_client \
        -connect 127.0.0.1:443 \
        -servername "$DOMAIN" \
        -CAfile "$ROOT_CRT" \
        2>/dev/null |
    grep -E "Verify return code" || true)"

if [[ "$VR" == *"0 (ok)"* ]]; then
    ok "OpenSSL verification: $VR"
else
    bad "OpenSSL verification: ${VR:-no result}"
fi

# =============================================================================
# FINAL SUMMARY
# =============================================================================

echo
echo "================================================================"
echo " INSTALLATION SUMMARY"
echo "================================================================"

if [[ $FAILED -eq 0 ]]; then

    echo -e "${GREEN}"
    echo " ALL DONE. SERVER SIDE IS WORKING."
    echo -e "${RESET}"

else

    echo -e "${YELLOW}"
    echo " FINISHED WITH FAILED CHECKS."
    echo " Review the output above."
    echo -e "${RESET}"

fi

echo
echo "Server IP      : $SERVER_IP"
echo "Website        : https://$DOMAIN"
echo "Certificate    : $SITE_CRT"
echo "Root CA        : $ROOT_CRT"
echo "Web root       : $WEB_ROOT"
echo "Client folder  : $CLIENT_DIR"

cat <<EOF

============================================================
 NEXT STEPS FOR WINDOWS
============================================================

PATH A: IF YOU ARE USING WSL (Linux inside Windows)
------------------------------------------------------------
Step 1 — In your WSL (Linux) terminal, copy the files to Windows:
  mkdir -p /mnt/c/Users/PGCP-ITISS/pki
  cp $CLIENT_DIR/$ROOT_CN.crt $CLIENT_DIR/windows_setup.ps1 /mnt/c/Users/PGCP-ITISS/pki/

Step 2 — Open Windows PowerShell AS ADMINISTRATOR and run:
  Remove-Item -Recurse -Force C:\mnt -ErrorAction SilentlyContinue
  cd C:\Users\PGCP-ITISS\pki
  powershell -ExecutionPolicy Bypass -File .\windows_setup.ps1

  (This cleans up any accidental C:\mnt folder, trusts the Root CA,
   and adds $DOMAIN to your Windows hosts file.)


PATH B: IF YOU ARE USING A REGULAR UBUNTU VM
------------------------------------------------------------
Step 1 — On Windows PowerShell, copy the files from Ubuntu using SCP:
  scp $(id -un)@$SERVER_IP:$CLIENT_DIR/$ROOT_CN.crt .
  scp $(id -un)@$SERVER_IP:$CLIENT_DIR/windows_setup.ps1 .

Step 2 — Open PowerShell AS ADMINISTRATOR in that folder and run:
  powershell -ExecutionPolicy Bypass -File .\windows_setup.ps1


FINAL STEP (BOTH PATH A AND PATH B)
------------------------------------------------------------
Step 3 — Completely close and reopen your browser.
Step 4 — Open: https://$DOMAIN
============================================================

Important Notes:
- Make sure Windows can reach $SERVER_IP (Bridged mode for VMs).
- Only copy the Root CA (.crt) to Windows — NEVER copy .key files.
- Firefox may need the Root CA imported manually in its settings.
- Edit your webpage anytime at: $WEB_ROOT/index.html
- Certificate valid for: $SITE_DAYS days.
============================================================
EOF

exit "$FAILED"
