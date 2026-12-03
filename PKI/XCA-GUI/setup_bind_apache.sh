#!/usr/bin/env bash
# setup_bind_apache.sh
#
# Sets up BIND9 (forward + reverse DNS) and Apache2 HTTPS for one website,
# using certificates already created in XCA (rootca, subca, serverca).
#
# Usage:  sudo ./setup_bind_apache.sh

set -Eeuo pipefail
trap 'echo; echo "ERROR at line $LINENO: $BASH_COMMAND" >&2' ERR

# ---------------------------------------------------------------- helpers ---

step() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
ok()   { printf '\033[1;32m[ok]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[warn]\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m[error]\033[0m %s\n' "$*" >&2; exit 1; }

[[ $EUID -eq 0 ]] || die "Run as root: sudo $0"

clean_input() {
    local s="$1"
    s="${s//$'\r'/}"
    s="${s#"${s%%[![:space:]]*}"}"
    s="${s%"${s##*[![:space:]]}"}"
    s="${s#\\}"
    s="${s%\\}"
    printf '%s' "$s"
}

ask() {   # ask VAR "Prompt" "default"
    local v=""
    IFS= read -r -p "$2 [$3]: " v || v=""
    v="$(clean_input "$v")"
    printf -v "$1" '%s' "${v:-$3}"
}

detect_ip() {
    local ip
    ip="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}' || true)"
    if [[ -z "$ip" ]]; then
        ip="$(ip -o -4 addr show scope global 2>/dev/null | awk '$2 !~ /^(lo|docker|br-|veth|virbr)/ {split($4,a,"/"); print a[1]; exit}' || true)"
    fi
    echo "${ip:-}"
}

valid_ip() {
    local ip="$1" a b c d
    [[ "$ip" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1
    IFS=. read -r a b c d <<< "$ip"
    (( a <= 255 && b <= 255 && c <= 255 && d <= 255 ))
}

valid_domain() {
    [[ "$1" =~ ^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}$ ]]
}

html_escape() {
    sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'
}

backup() {
    if [[ -f "$1" && ! -f "$1.bak" ]]; then
        cp -a "$1" "$1.bak"
    fi
    return 0
}

# ------------------------------------------------------------------ inputs ---

echo "=============================================="
echo "  BIND9 + Apache2 HTTPS setup"
echo "=============================================="

if [[ -z "${SERVER_IP:-}" ]]; then
    DEF_IP="$(detect_ip)"
    while true; do
        ask SERVER_IP "Server IP address" "$DEF_IP"
        valid_ip "$SERVER_IP" && break
        echo "Invalid IPv4 address: $SERVER_IP"
        DEF_IP=""
    done
fi
SERVER_IP="$(clean_input "$SERVER_IP")"
valid_ip "$SERVER_IP" || die "Invalid IPv4 address: $SERVER_IP"

if [[ -z "${DOMAIN:-}" ]]; then
    while true; do
        ask DOMAIN "Website domain" "www.example.com"
        DOMAIN="${DOMAIN,,}"
        valid_domain "$DOMAIN" && break
        echo "Invalid domain: $DOMAIN"
    done
fi
DOMAIN="$(clean_input "${DOMAIN,,}")"
valid_domain "$DOMAIN" || die "Invalid domain: $DOMAIN"

[[ -n "${CERT_DIR:-}"   ]] || ask CERT_DIR   "Folder containing the certificates" "/home/pki/PKI"
[[ -n "${ROOT_CRT:-}"   ]] || ask ROOT_CRT   "Root CA file"                       "rootca.crt"
[[ -n "${SUB_CRT:-}"    ]] || ask SUB_CRT    "Sub CA file"                        "subca.crt"
[[ -n "${SITE_CRT:-}"   ]] || ask SITE_CRT   "Website certificate"                "serverca.crt"
[[ -n "${SITE_KEY:-}"   ]] || ask SITE_KEY   "Website private key"                "serverca.key"
[[ -n "${FORWARDER:-}"  ]] || ask FORWARDER  "DNS forwarder (public DNS)"         "8.8.8.8"
[[ -n "${PAGE_TITLE:-}" ]] || ask PAGE_TITLE "Web page heading"                   "Live on $DOMAIN"
[[ -n "${PAGE_TEXT:-}"  ]] || ask PAGE_TEXT  "Web page summary line"              "Served over HTTPS with BIND9 DNS and Apache2."

if [[ -z "${CUSTOM_LINES:-}" ]]; then
    echo
    echo "Enter extra lines/notes to display on the page (one per line; blank line to finish):"
    CUSTOM_LINES=""
    while true; do
        line=""
        IFS= read -r -p "  + " line || line=""
        line="$(clean_input "$line")"
        [[ -z "$line" ]] && break
        if [[ -n "$CUSTOM_LINES" ]]; then
            CUSTOM_LINES="${CUSTOM_LINES}"$'\n'"${line}"
        else
            CUSTOM_LINES="${line}"
        fi
    done
fi

CERT_DIR="$(clean_input "$CERT_DIR")"
ROOT_CRT="$(clean_input "$ROOT_CRT")"
SUB_CRT="$(clean_input "$SUB_CRT")"
SITE_CRT="$(clean_input "$SITE_CRT")"
SITE_KEY="$(clean_input "$SITE_KEY")"
FORWARDER="$(clean_input "$FORWARDER")"

valid_ip "$FORWARDER" || die "Invalid forwarder IP: $FORWARDER"

# ----------------------------------------------------------------- derived ---

if [[ "$DOMAIN" == www.* ]]; then
    ZONE="${DOMAIN#www.}"
    LABEL="www"
elif [[ "$DOMAIN" == *.*.* ]]; then
    ZONE="${DOMAIN#*.}"
    LABEL="${DOMAIN%%.*}"
else
    ZONE="$DOMAIN"
    LABEL="@"
fi

ALIAS=""
[[ "$LABEL" == "www" ]] && ALIAS="$ZONE"
SHORT="${ZONE%%.*}"

IFS=. read -r O1 O2 O3 O4 <<< "$SERVER_IP"
REV_ZONE="$O3.$O2.$O1.in-addr.arpa"
SUBNET="$O1.$O2.$O3.0/24"

ZONE_FILE="/etc/bind/db.$ZONE"
REV_FILE="/etc/bind/db.$O1.$O2.$O3"
WEB_ROOT="/var/www/html"
SITE_CONF="/etc/apache2/sites-available/$SHORT-ssl.conf"
SERIAL="$(date +%Y%m%d)01"

CERT_DIR="${CERT_DIR%/}"
ROOT_PATH="$CERT_DIR/$ROOT_CRT"
SUB_PATH="$CERT_DIR/$SUB_CRT"
SITE_PATH="$CERT_DIR/$SITE_CRT"
KEY_PATH="$CERT_DIR/$SITE_KEY"
CHAIN_PATH="$CERT_DIR/fullchain.crt"

# ----------------------------------------------------------------- summary ---

echo
echo "-------------- Summary --------------"
printf '  %-16s %s\n' "Server IP"       "$SERVER_IP"
printf '  %-16s %s\n' "Website"         "$DOMAIN${ALIAS:+  (alias: $ALIAS)}"
printf '  %-16s %s\n' "DNS zone"        "$ZONE"
printf '  %-16s %s\n' "Reverse zone"    "$REV_ZONE"
printf '  %-16s %s\n' "Certificates"    "$CERT_DIR"
printf '  %-16s %s\n' "Forwarder"       "$FORWARDER"
printf '  %-16s %s\n' "Page heading"    "$PAGE_TITLE"
printf '  %-16s %s\n' "Zone serial"     "$SERIAL"
echo "-------------------------------------"
read -r -p "Continue? [Y/n]: " GO || GO=""
GO="$(clean_input "$GO")"
[[ "${GO:-y}" =~ ^[Yy]$ ]] || die "Cancelled."

# -------------------------------------------------- 1. check certificates ---

step "1/6  Checking certificate files"

for f in "$ROOT_PATH" "$SUB_PATH" "$SITE_PATH" "$KEY_PATH"; do
    [[ -s "$f" ]] || die "Missing or empty file: $f (create/export certs in XCA first and copy to $CERT_DIR)"
    ok "found $f"
done

if grep -q "ENCRYPTED" "$KEY_PATH"; then
    die "$KEY_PATH is encrypted. Re-export it from XCA with encryption turned off."
fi

CERT_PUB="$(openssl x509 -in "$SITE_PATH" -noout -pubkey | openssl md5)"
KEY_PUB="$(openssl pkey -in "$KEY_PATH" -pubout | openssl md5)"
[[ "$CERT_PUB" == "$KEY_PUB" ]] || die "The private key does not match the website certificate."
ok "private key matches the certificate"

SAN_TEXT="$(openssl x509 -in "$SITE_PATH" -noout -ext subjectAltName 2>/dev/null || true)"
if ! grep -q "DNS:$DOMAIN" <<< "$SAN_TEXT"; then
    warn "Certificate SAN does not contain DNS:$DOMAIN. Browsers may show a name warning."
fi

# ------------------------------------------------------ 2. install packages ---

step "2/6  Installing packages"

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq apache2 bind9 dnsutils openssl curl ca-certificates
ok "apache2 and bind9 installed"

# ------------------------------------------------------ 3. build full chain ---

step "3/6  Building the certificate chain"

cat "$SITE_PATH" "$SUB_PATH" > "$CHAIN_PATH"
chmod 644 "$CHAIN_PATH"
chmod 600 "$KEY_PATH"
openssl verify -CAfile "$ROOT_PATH" -untrusted "$SUB_PATH" "$SITE_PATH" \
    || die "Certificate chain verification failed."
ok "fullchain created: $CHAIN_PATH"

# ------------------------------------------------------------ 4. BIND9 DNS ---

step "4/6  Configuring BIND9"

backup /etc/bind/named.conf.options
backup /etc/bind/named.conf.local

cat > /etc/bind/named.conf.options <<EOF
options {
    directory "/var/cache/bind";

    listen-on { 127.0.0.1; $SERVER_IP; };
    listen-on-v6 { none; };

    allow-query { any; };
    recursion yes;
    allow-recursion { 127.0.0.1; $SUBNET; };

    forwarders {
        $FORWARDER;
    };

    dnssec-validation auto;
};
EOF

touch /etc/bind/named.conf.local

if ! grep -qE "zone[[:space:]]+\"$ZONE\"" /etc/bind/named.conf.local; then
    cat >> /etc/bind/named.conf.local <<EOF

zone "$ZONE" {
    type master;
    file "$ZONE_FILE";
};
EOF
fi

if ! grep -qE "zone[[:space:]]+\"$REV_ZONE\"" /etc/bind/named.conf.local; then
    cat >> /etc/bind/named.conf.local <<EOF

zone "$REV_ZONE" {
    type master;
    file "$REV_FILE";
};
EOF
fi

HOST_RECORD=""
if [[ "$LABEL" != "@" && "$LABEL" != "ns" ]]; then
    HOST_RECORD="$LABEL     IN  A      $SERVER_IP"
fi

cat > "$ZONE_FILE" <<EOF
\$TTL    604800
@   IN  SOA ns.$ZONE. root.$ZONE. (
            $SERIAL     ; Serial (YYYYMMDDNN)
            604800      ; Refresh
            86400       ; Retry
            2419200     ; Expire
            604800 )    ; Negative Cache TTL
;
@       IN  NS     ns.$ZONE.
ns      IN  A      $SERVER_IP
@       IN  A      $SERVER_IP
$HOST_RECORD
EOF

cat > "$REV_FILE" <<EOF
\$TTL    604800
@   IN  SOA ns.$ZONE. root.$ZONE. (
            $SERIAL     ; Serial (YYYYMMDDNN)
            604800      ; Refresh
            86400       ; Retry
            2419200     ; Expire
            604800 )    ; Negative Cache TTL
;
@       IN  NS   ns.$ZONE.
$O4     IN  PTR  $DOMAIN.
EOF

named-checkconf
named-checkzone "$ZONE" "$ZONE_FILE"
named-checkzone "$REV_ZONE" "$REV_FILE"

BIND_SVC="bind9"
systemctl cat named.service >/dev/null 2>&1 && BIND_SVC="named"

systemctl enable "$BIND_SVC" >/dev/null 2>&1 || true
systemctl restart "$BIND_SVC"
sleep 2
systemctl is-active --quiet "$BIND_SVC" || die "BIND9 failed to start. Check: journalctl -u $BIND_SVC -n 30"
ok "BIND9 is running"

# ------------------------------------------------------- 5. Apache2 HTTPS ---

step "5/6  Configuring Apache2"

T="$(printf '%s' "$PAGE_TITLE" | html_escape)"
M="$(printf '%s' "$PAGE_TEXT"  | html_escape)"

EXTRA_HTML=""
if [[ -n "$CUSTOM_LINES" ]]; then
    EXTRA_HTML="<ul>"$'\n'
    while IFS= read -r item; do
        [[ -n "$item" ]] || continue
        esc_item="$(printf '%s' "$item" | html_escape)"
        EXTRA_HTML+="<li>${esc_item}</li>"$'\n'
    done <<< "$CUSTOM_LINES"
    EXTRA_HTML+="</ul>"
fi

mkdir -p "$WEB_ROOT"
backup "$WEB_ROOT/index.html"
cat > "$WEB_ROOT/index.html" <<EOF
<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<title>$T</title>
</head>
<body>
<h1>$T</h1>
<p>$M</p>
$EXTRA_HTML
</body>
</html>
EOF

ALIAS_LINE=""
[[ -n "$ALIAS" ]] && ALIAS_LINE="ServerAlias $ALIAS"

cat > "$SITE_CONF" <<EOF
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
    SSLCertificateFile    $CHAIN_PATH
    SSLCertificateKeyFile $KEY_PATH

    ErrorLog  \${APACHE_LOG_DIR}/$SHORT-error.log
    CustomLog \${APACHE_LOG_DIR}/$SHORT-access.log combined
</VirtualHost>
EOF

echo "ServerName $DOMAIN" > /etc/apache2/conf-available/servername.conf
a2enconf servername >/dev/null
a2enmod ssl >/dev/null
a2ensite "$SHORT-ssl" >/dev/null

apache2ctl configtest
systemctl enable apache2 >/dev/null 2>&1 || true
systemctl restart apache2
systemctl is-active --quiet apache2 || die "Apache failed to start. Check: tail -n 30 /var/log/apache2/error.log"
ok "Apache2 is running"

if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
    ufw allow 80/tcp  >/dev/null
    ufw allow 443/tcp >/dev/null
    ufw allow 53/tcp  >/dev/null
    ufw allow 53/udp  >/dev/null
    ok "firewall: opened ports 80, 443 and 53"
fi

# ---------------------------------------------------------------- 6. tests ---

step "6/6  Testing"

FAILS=0
check() {
    local desc="$1" want="$2" out
    shift 2
    out="$("$@" 2>&1 || true)"
    if grep -qF -- "$want" <<< "$out"; then
        ok "$desc"
    else
        warn "$desc  (expected: $want)"
        FAILS=$((FAILS + 1))
    fi
}

echo
echo "\$ dig @127.0.0.1 $DOMAIN +short"
dig @127.0.0.1 "$DOMAIN" +short
echo
echo "\$ dig @127.0.0.1 -x $SERVER_IP +short"
dig @127.0.0.1 -x "$SERVER_IP" +short
echo
echo "\$ curl -I https://$DOMAIN/"
curl -I -sS --max-time 10 --cacert "$ROOT_PATH" --resolve "$DOMAIN:443:127.0.0.1" "https://$DOMAIN/" || true
echo

check "DNS forward lookup"  "$SERVER_IP" dig @127.0.0.1 "$DOMAIN" +short
check "DNS reverse lookup"  "$DOMAIN."   dig @127.0.0.1 -x "$SERVER_IP" +short
check "HTTPS responds 200"  "200"        curl -sS -o /dev/null -w '%{http_code}' --max-time 10 \
                                         --cacert "$ROOT_PATH" --resolve "$DOMAIN:443:127.0.0.1" "https://$DOMAIN/"
check "TLS chain verifies"  "Verify return code: 0" \
    bash -c "printf '' | openssl s_client -connect 127.0.0.1:443 -servername \"\$1\" -CAfile \"\$2\" 2>/dev/null" _ "$DOMAIN" "$ROOT_PATH"

echo
echo "=============================================="
if (( FAILS == 0 )); then
    printf '\033[1;32m  Setup complete. All tests passed.\033[0m\n'
else
    printf '\033[1;33m  Setup finished with %d failed test(s).\033[0m\n' "$FAILS"
fi
echo "=============================================="
cat <<EOF

On the Windows machine:
  1. Import into certmgr.msc:
       $ROOT_CRT  -> Trusted Root Certification Authorities
       $SUB_CRT   -> Intermediate Certification Authorities
  2. Add this line to C:\\Windows\\System32\\drivers\\etc\\hosts (Notepad as Administrator):
       $SERVER_IP  $DOMAIN${ALIAS:+ $ALIAS}
  3. Run:  ipconfig /flushdns
  4. Open: https://$DOMAIN

Backups of replaced files end in .bak (for example /etc/bind/named.conf.options.bak).
EOF
```[cite: 1]

What domain, IP, and page heading/lines do you want to host in your next run?
