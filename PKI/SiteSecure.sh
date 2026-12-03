#!/usr/bin/env bash
set -Eeuo pipefail

trap 'echo ""; echo "Error at line $LINENO: $BASH_COMMAND" >&2' ERR

PAUSE="${PAUSE:-yes}"
HOST_SHORT="$(hostname -s 2>/dev/null || uname -n 2>/dev/null || echo localhost)"
CURR_USER="$(id -un)"

prompt_line() {
    local sig='#'
    [[ "$EUID" -ne 0 ]] && sig='$'
    printf '\n%s@%s:%s%s %s\n' "$CURR_USER" "$HOST_SHORT" "$PWD" "$sig" "$*"
}

stop_step() {
    if [[ "$PAUSE" == "yes" ]]; then
        echo ""
        read -r -p "Press Enter to continue..." _
    fi
}

run_one() {
    prompt_line "$*"
    "$@"
}

run_dl() {
    prompt_line "$*"
    "$@" 2>&1 | head -n 20
}

detect_ip() {
    local ip
    ip="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}' || true)"
    if [[ -z "$ip" ]]; then
        ip="$(ip -o -4 addr show scope global 2>/dev/null | awk '$2 !~ /^(docker|br-|veth|virbr)/ {split($4,a,"/"); print a[1]; exit}' || true)"
    fi
    echo "$ip"
}

detect_win_profile_linux() {
    local win_prof=""
    if command -v cmd.exe >/dev/null 2>&1 && command -v wslpath >/dev/null 2>&1; then
        win_prof="$(cmd.exe /c "echo %USERPROFILE%" 2>/dev/null | tr -d '\r\n' || true)"
        if [[ -n "$win_prof" && "$win_prof" != *"%USERPROFILE%"* ]]; then
            wslpath -u "$win_prof" 2>/dev/null || true
            return 0
        fi
    fi
    local u=""
    u="$(ls -1 /mnt/c/Users 2>/dev/null | grep -vE '^(Public|Default|Default User|All Users)$' | head -n 1 || true)"
    [[ -n "$u" ]] && echo "/mnt/c/Users/$u" || echo "/mnt/c/Users/$CURR_USER"
}

ask_exact() {
    local __v=""
    local __default="$2"
    if [[ -n "$__default" ]]; then
        printf '%s [%s]: ' "$1" "$__default" >&2
    else
        printf '%s: ' "$1" >&2
    fi
    read -r __v || __v=""
    if [[ -z "$__v" && -n "$__default" ]]; then
        __v="$__default"
    fi
    printf '%s' "$__v"
}

# --- Inputs (Exact User Value Preserved) ---

if [[ -z "${SERVER_IP:-}" ]]; then
    DEF_IP="$(detect_ip)"
    while true; do
        SERVER_IP="$(ask_exact "Server IP" "$DEF_IP")"
        [[ -n "$SERVER_IP" ]] && break
        echo "Server IP cannot be empty."
    done
fi

if [[ -z "${DOMAIN:-}" ]]; then
    while true; do
        DOMAIN="$(ask_exact "Domain" "")"
        [[ -n "$DOMAIN" ]] && break
        echo "Domain cannot be empty."
    done
fi

if [[ -z "${WEB_CONTENT:-}" ]]; then
    echo ""
    echo "1) Simple page (exact heading and text)"
    echo "2) Paste raw HTML / text (finish with END on its own line)"
    echo "3) Read existing file path"
    CHOICE="$(ask_exact "Select (1/2/3)" "1")"

    case "$CHOICE" in
        2)
            echo "Enter content below, then type END on its own line:"
            WEB_CONTENT=""
            while IFS= read -r line; do
                [[ "$line" == "END" ]] && break
                WEB_CONTENT+="$line"$'\n'
            done
            ;;
        3)
            while true; do
                HTML_PATH="$(ask_exact "File path" "")"
                HTML_PATH="${HTML_PATH/#\~/$HOME}"
                if [[ -f "$HTML_PATH" ]]; then
                    WEB_CONTENT="$(cat "$HTML_PATH")"
                    break
                fi
                echo "File not found: $HTML_PATH"
            done
            ;;
        *)
            PAGE_TITLE="$(ask_exact "Heading" "")"
            PAGE_TEXT="$(ask_exact "Message" "")"
            WEB_CONTENT="<!DOCTYPE html>
<html>
<head>
<meta charset=\"utf-8\">
<title>${PAGE_TITLE}</title>
</head>
<body>
<h1>${PAGE_TITLE}</h1>
<p>${PAGE_TEXT}</p>
</body>
</html>"
            ;;
    esac
fi

C="${C:-IN}"
ST="${ST:-MH}"
L="${L:-Pune}"
O="${O:-CDAC}"
OU="${OU:-ACTS}"
EMAIL="${EMAIL:-}"

ROOT_CN="${ROOT_CN:-rootCA11}"
SUB_CN="${SUB_CN:-subCA11}"
KEY_BITS="${KEY_BITS:-2048}"
ROOT_DAYS="${ROOT_DAYS:-3650}"
SUB_DAYS="${SUB_DAYS:-1825}"
SITE_DAYS="${SITE_DAYS:-365}"

INSTALL_DNS="${INSTALL_DNS:-yes}"
DNS_FORWARDER="${DNS_FORWARDER:-8.8.8.8}"
INSTALL_SSH="${INSTALL_SSH:-yes}"
ADD_LOCAL_HOSTS="${ADD_LOCAL_HOSTS:-yes}"
FORCE="${FORCE:-yes}"

SUDO=""
[[ $EUID -ne 0 ]] && SUDO="sudo"

TARGET_USER="${SUDO_USER:-$CURR_USER}"
TARGET_HOME="$(getent passwd "$TARGET_USER" 2>/dev/null | cut -d: -f6 || true)"
[[ -z "$TARGET_HOME" ]] && TARGET_HOME="$HOME"
WORK_DIR="${WORK_DIR:-$TARGET_HOME/pki}"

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
SUB_EXT="$SUB_DIR/subca_ext.cnf"

SITE_KEY="$WEB_DIR/private/$SHORT.key"
SITE_CRT="$WEB_DIR/certs/$SHORT.crt"
SITE_CSR="$WEB_DIR/csr/$SHORT.csr"
SITE_EXT="$WEB_DIR/server_ext.cnf"
FULLCHAIN="$WEB_DIR/certs/fullchain.crt"

APACHE_VHOST="/etc/apache2/sites-available/$SHORT-ssl.conf"
APACHE_SERVERNAME_CONF="/etc/apache2/conf-available/servername.conf"
BIND_LOCAL_CONF="/etc/bind/named.conf.local"
BIND_OPTIONS_CONF="/etc/bind/named.conf.options"
ZONE_FILE="/etc/bind/db.$ZONE"

subj() {
    local s="/C=$C/ST=$ST/L=$L/O=$O/OU=$OU/CN=$1"
    [[ -n "$EMAIL" ]] && s+="/emailAddress=$EMAIL"
    echo "$s"
}

# --- 1. APT Update & Install ---

export DEBIAN_FRONTEND=noninteractive
PKGS=(openssl apache2 curl ca-certificates)
[[ "$INSTALL_DNS" == "yes" ]] && PKGS+=(bind9 dnsutils)
[[ "$INSTALL_SSH" == "yes" ]] && PKGS+=(openssh-server)

run_dl $SUDO apt-get update
stop_step

run_dl $SUDO apt-get install -y "${PKGS[@]}"
stop_step

# --- 2. PKI Directories (One by One) ---

run_one mkdir -p "$ROOT_DIR/certs" "$ROOT_DIR/csr" "$ROOT_DIR/private"
run_one mkdir -p "$SUB_DIR/certs" "$SUB_DIR/csr" "$SUB_DIR/private"
run_one mkdir -p "$WEB_DIR/certs" "$WEB_DIR/csr" "$WEB_DIR/private"
run_one mkdir -p "$CLIENT_DIR"
run_one chmod 700 "$ROOT_DIR/private" "$SUB_DIR/private" "$WEB_DIR/private"
run_one ls -la "$WORK_DIR"
echo "PKI base path   : $WORK_DIR"
echo "Root CA dir     : $ROOT_DIR"
echo "Sub CA dir      : $SUB_DIR"
echo "Web PKI dir     : $WEB_DIR"
echo "Client bundle   : $CLIENT_DIR"
stop_step

# --- 3. Root CA ---

if [[ ! -f "$ROOT_CRT" || "$FORCE" == "yes" ]]; then
    run_one openssl genrsa -out "$ROOT_KEY" "$KEY_BITS"
    run_one chmod 600 "$ROOT_KEY"
    run_one openssl req -x509 -new -nodes -key "$ROOT_KEY" -sha256 -days "$ROOT_DAYS" -subj "$(subj "$ROOT_CN")" -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign" -addext "subjectKeyIdentifier=hash" -out "$ROOT_CRT"
    FORCE_SUB=yes
fi
run_one openssl x509 -in "$ROOT_CRT" -noout -subject -issuer -dates
echo "Root key path   : $ROOT_KEY"
echo "Root cert path  : $ROOT_CRT"
stop_step

# --- 4. Subordinate CA ---

if [[ ! -f "$SUB_CRT" || "$FORCE" == "yes" || "${FORCE_SUB:-no}" == "yes" ]]; then
    run_one openssl genrsa -out "$SUB_KEY" "$KEY_BITS"
    run_one chmod 600 "$SUB_KEY"
    run_one openssl req -new -key "$SUB_KEY" -subj "$(subj "$SUB_CN")" -out "$SUB_CSR"

    cat > "$SUB_EXT" <<EOF
basicConstraints=critical,CA:TRUE,pathlen:0
keyUsage=critical,keyCertSign,cRLSign
subjectKeyIdentifier=hash
authorityKeyIdentifier=keyid,issuer
EOF

    run_one openssl x509 -req -in "$SUB_CSR" -CA "$ROOT_CRT" -CAkey "$ROOT_KEY" -CAcreateserial -out "$SUB_CRT" -days "$SUB_DAYS" -sha256 -extfile "$SUB_EXT"
    FORCE_SITE=yes
fi
run_one openssl x509 -in "$SUB_CRT" -noout -subject -issuer -dates
echo "Sub ext path    : $SUB_EXT"
echo "Sub key path    : $SUB_KEY"
echo "Sub CSR path    : $SUB_CSR"
echo "Sub cert path   : $SUB_CRT"
stop_step

# --- 5. Website Certificate & Chain ---

if [[ ! -f "$SITE_CRT" || "$FORCE" == "yes" || "${FORCE_SITE:-no}" == "yes" ]]; then
    run_one openssl genrsa -out "$SITE_KEY" "$KEY_BITS"
    run_one chmod 600 "$SITE_KEY"
    run_one openssl req -new -key "$SITE_KEY" -subj "$(subj "$DOMAIN")" -out "$SITE_CSR"

    {
        echo "basicConstraints=critical,CA:FALSE"
        echo "keyUsage=critical,digitalSignature,keyEncipherment"
        echo "extendedKeyUsage=serverAuth"
        echo "subjectKeyIdentifier=hash"
        echo "authorityKeyIdentifier=keyid,issuer"
        echo "subjectAltName=@alt_names"
        echo ""
        echo "[alt_names]"
        echo "DNS.1=$DOMAIN"
        n=2
        [[ -n "$ALIAS" ]] && { echo "DNS.$n=$ALIAS"; n=$((n+1)); }
        echo "IP.1=$SERVER_IP"
    } > "$SITE_EXT"

    run_one openssl x509 -req -in "$SITE_CSR" -CA "$SUB_CRT" -CAkey "$SUB_KEY" -CAcreateserial -out "$SITE_CRT" -days "$SITE_DAYS" -sha256 -extfile "$SITE_EXT"
fi

run_one bash -c "cat '$SITE_CRT' '$SUB_CRT' > '$FULLCHAIN'"
run_one openssl x509 -in "$SITE_CRT" -noout -subject -issuer -dates -ext subjectAltName
run_one openssl verify -CAfile "$ROOT_CRT" -untrusted "$SUB_CRT" "$SITE_CRT"
echo "Site ext path   : $SITE_EXT"
echo "Site key path   : $SITE_KEY"
echo "Site CSR path   : $SITE_CSR"
echo "Site cert path  : $SITE_CRT"
echo "Fullchain path  : $FULLCHAIN"
stop_step

# --- 6. BIND9 DNS ---

if [[ "$INSTALL_DNS" == "yes" ]]; then
    run_one $SUDO mkdir -p "$(dirname "$ZONE_FILE")"
    run_one $SUDO touch "$BIND_LOCAL_CONF"

    if ! grep -q "zone \"$ZONE\"" "$BIND_LOCAL_CONF"; then
        $SUDO tee -a "$BIND_LOCAL_CONF" >/dev/null <<EOF

zone "$ZONE" {
    type master;
    file "$ZONE_FILE";
};
EOF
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

    if [[ -f "$BIND_OPTIONS_CONF" && ! -f "${BIND_OPTIONS_CONF}.orig" ]]; then
        $SUDO cp "$BIND_OPTIONS_CONF" "${BIND_OPTIONS_CONF}.orig"
    fi

    $SUDO tee "$BIND_OPTIONS_CONF" >/dev/null <<EOF
options {
    directory "/var/cache/bind";
    forwarders { $DNS_FORWARDER; };
    dnssec-validation auto;
    listen-on-v6 { any; };
    allow-query { any; };
};
EOF

    echo "BIND config paths:"
    echo "  Local conf path : $BIND_LOCAL_CONF"
    echo "  Zone file path  : $ZONE_FILE"
    echo "  Options path    : $BIND_OPTIONS_CONF"

    run_one $SUDO named-checkconf
    run_one $SUDO named-checkzone "$ZONE" "$ZONE_FILE"
    stop_step

    run_one $SUDO systemctl enable --now named.service
    run_one $SUDO systemctl restart named.service
    sleep 2
    run_one dig @127.0.0.1 "$DOMAIN" +noall +answer
    stop_step
fi

# --- 7. Apache HTTPS ---

run_one $SUDO mkdir -p "$SSL_DIR"
run_one $SUDO mkdir -p "$WEB_ROOT"
run_one $SUDO cp "$FULLCHAIN" "$SSL_DIR/fullchain.crt"
run_one $SUDO cp "$SITE_KEY" "$SSL_DIR/$SHORT.key"
run_one $SUDO chown root:root "$SSL_DIR/fullchain.crt" "$SSL_DIR/$SHORT.key"
run_one $SUDO chmod 644 "$SSL_DIR/fullchain.crt"
run_one $SUDO chmod 600 "$SSL_DIR/$SHORT.key"

printf '%s\n' "$WEB_CONTENT" | $SUDO tee "$WEB_ROOT/index.html" >/dev/null
run_one cat "$WEB_ROOT/index.html"
echo "Web root path   : $WEB_ROOT"
echo "Web index path  : $WEB_ROOT/index.html"
stop_step

ALIAS_LINE=""
[[ -n "$ALIAS" ]] && ALIAS_LINE="ServerAlias $ALIAS"

$SUDO tee "$APACHE_VHOST" >/dev/null <<EOF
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

echo "ServerName $DOMAIN" | $SUDO tee "$APACHE_SERVERNAME_CONF" >/dev/null
run_one $SUDO a2enconf servername
run_one $SUDO a2enmod ssl rewrite
run_one $SUDO a2ensite "$SHORT-ssl"

for f in /etc/apache2/sites-enabled/*.conf; do
    [[ -e "$f" || -L "$f" ]] || continue
    name="$(basename "$f" .conf)"
    [[ "$name" == "$SHORT-ssl" ]] && continue
    broken=no
    while read -r _ p; do
        p="${p//\"/}"
        [[ -n "$p" && ! -s "$p" ]] && broken=yes
    done < <(grep -hE '^[[:space:]]*SSLCertificate(Key)?File' "$f" 2>/dev/null || true)
    [[ "$broken" == "yes" ]] && $SUDO a2dissite "$name" >/dev/null
done

echo "Apache config paths:"
echo "  VHost file path : $APACHE_VHOST"
echo "  ServerName path : $APACHE_SERVERNAME_CONF"
echo "  SSL dir path    : $SSL_DIR"
echo "  SSL cert path   : $SSL_DIR/fullchain.crt"
echo "  SSL key path    : $SSL_DIR/$SHORT.key"

run_one $SUDO apache2ctl configtest
stop_step

run_one $SUDO systemctl enable --now apache2
run_one $SUDO systemctl restart apache2
run_one systemctl status apache2 --no-pager -l
stop_step

# --- 8. Firewall & Local Hosts ---

if command -v ufw >/dev/null 2>&1 && $SUDO ufw status 2>/dev/null | grep -q "Status: active"; then
    run_one $SUDO ufw allow 80/tcp
    run_one $SUDO ufw allow 443/tcp
    [[ "$INSTALL_DNS" == "yes" ]] && run_one $SUDO ufw allow 53
    [[ "$INSTALL_SSH" == "yes" ]] && run_one $SUDO ufw allow 22/tcp
    run_one $SUDO ufw status
    stop_step
fi

if [[ "$ADD_LOCAL_HOSTS" == "yes" ]] && ! grep -qE "[[:space:]]$DOMAIN([[:space:]]|$)" /etc/hosts; then
    echo "127.0.0.1   $DOMAIN" | $SUDO tee -a /etc/hosts >/dev/null
    run_one grep "$DOMAIN" /etc/hosts
    echo "Hosts file path : /etc/hosts"
    stop_step
fi

# --- 9. Windows Client Files ---

run_one cp "$ROOT_CRT" "$CLIENT_DIR/$ROOT_CN.crt"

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

sed -i "s|@@IP@@|$SERVER_IP|; s|@@DOMAIN@@|$DOMAIN|; s|@@ROOT@@|$ROOT_CN|" "$CLIENT_DIR/windows_setup.ps1"
run_one ls -lh "$CLIENT_DIR"
echo "Client dir path : $CLIENT_DIR"
echo "Client CA path  : $CLIENT_DIR/$ROOT_CN.crt"
echo "Client PS1 path : $CLIENT_DIR/windows_setup.ps1"
stop_step

# --- 10. TLS and HTTPS Verification ---

run_one diff -u <(openssl x509 -in "$SITE_CRT" -noout -pubkey) <(openssl pkey -in "$SITE_KEY" -pubout)
stop_step

run_one curl -I -sS --max-time 10 --cacert "$ROOT_CRT" --resolve "$DOMAIN:443:127.0.0.1" "https://$DOMAIN/"
stop_step

run_one bash -c "echo | openssl s_client -connect 127.0.0.1:443 -servername '$DOMAIN' -CAfile '$ROOT_CRT' 2>/dev/null | grep -E 'Verify return code|s:|i:'"
stop_step

# --- Configuration Paths & Next Steps ---

WIN_PROFILE_LINUX="${WIN_PROFILE_LINUX:-$(detect_win_profile_linux)}"
WIN_LINUX_DIR="$WIN_PROFILE_LINUX/pki"
if command -v wslpath >/dev/null 2>&1; then
    WIN_PS_DIR="$(wslpath -w "$WIN_LINUX_DIR" 2>/dev/null || echo "$WIN_LINUX_DIR")"
else
    WIN_PS_DIR="$WIN_LINUX_DIR"
fi

cat <<EOF

============================================================
ALL CONFIGURATION & ARTIFACT PATHS
============================================================
PKI Work Dir    : $WORK_DIR
Root CA Key     : $ROOT_KEY
Root CA Cert    : $ROOT_CRT
Sub CA Key      : $SUB_KEY
Sub CA CSR      : $SUB_CSR
Sub CA Ext      : $SUB_EXT
Sub CA Cert     : $SUB_CRT
Site Key        : $SITE_KEY
Site CSR        : $SITE_CSR
Site Ext        : $SITE_EXT
Site Cert       : $SITE_CRT
Full Chain      : $FULLCHAIN
BIND Local Conf : $BIND_LOCAL_CONF
BIND Zone File  : $ZONE_FILE
BIND Options    : $BIND_OPTIONS_CONF
Apache VHost    : $APACHE_VHOST
Apache ServerNm : $APACHE_SERVERNAME_CONF
Apache SSL Dir  : $SSL_DIR
Apache Cert     : $SSL_DIR/fullchain.crt
Apache Key      : $SSL_DIR/$SHORT.key
Web Root Dir    : $WEB_ROOT
Web Index File  : $WEB_ROOT/index.html
Hosts File      : /etc/hosts
Client Dir      : $CLIENT_DIR
Client Root CA  : $CLIENT_DIR/$ROOT_CN.crt
Client PS1 File : $CLIENT_DIR/windows_setup.ps1

============================================================
NEXT STEPS FOR WINDOWS
============================================================

Server Host : $HOST_SHORT
Server User : $TARGET_USER
Server IP   : $SERVER_IP
Website     : https://$DOMAIN
Win Target  : $WIN_PS_DIR

PATH A: IF YOU ARE USING WSL (Linux inside Windows)
------------------------------------------------------------
Step 1 — In your WSL terminal, copy the files to Windows:
  mkdir -p "$WIN_LINUX_DIR"
  cp "$CLIENT_DIR/$ROOT_CN.crt" "$CLIENT_DIR/windows_setup.ps1" "$WIN_LINUX_DIR/"

Step 2 — Open Windows PowerShell AS ADMINISTRATOR and run:
  cd "$WIN_PS_DIR"
  powershell -ExecutionPolicy Bypass -File .\\windows_setup.ps1

PATH B: IF YOU ARE USING A SEPARATE UBUNTU VM
------------------------------------------------------------
Step 1 — On Windows PowerShell, copy the files via SCP:
  scp $TARGET_USER@$SERVER_IP:$CLIENT_DIR/$ROOT_CN.crt .
  scp $TARGET_USER@$SERVER_IP:$CLIENT_DIR/windows_setup.ps1 .

Step 2 — Open PowerShell AS ADMINISTRATOR in that folder and run:
  powershell -ExecutionPolicy Bypass -File .\\windows_setup.ps1

FINAL STEP
------------------------------------------------------------
- Close and reopen your browser, then open https://$DOMAIN
- Keep .key files on the server only; copy only $ROOT_CN.crt to Windows.
- Edit your webpage anytime at $WEB_ROOT/index.html
============================================================
EOF
