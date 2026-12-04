#!/usr/bin/env bash
# setup_bind_apache.sh
#
# Sets up BIND9 (forward + reverse DNS) and Apache2 HTTPS for one website,
# using certificates already created in XCA (rootca, subca, serverca).
#
# Every command is shown with its full output, exactly like typing it by hand,
# and the script pauses after each stage so you can take a screenshot.
#
# Usage:        sudo ./setup_bind_apache.sh
# No pauses:    sudo PAUSE=no ./setup_bind_apache.sh
set -Eeuo pipefail
trap 'echo; echo "ERROR at line $LINENO: $BASH_COMMAND" >&2' ERR

# ---------------------------------------------------------------- helpers ---

step() { printf '\n\033[1;34m================ %s ================\033[0m\n' "$*"; }
ok()   { printf '\033[1;32m[ok]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[warn]\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m[error]\033[0m %s\n' "$*" >&2; exit 1; }
info() { printf '\033[1;36m# %s\033[0m\n' "$*"; }

[[ $EUID -eq 0 ]] || die "Run as root: sudo $0"

HOST_NAME="$(hostname)"

show_cmd() {
    printf '\n\033[1;32mroot@%s\033[0m:\033[1;34m%s\033[0m# \033[1;37m%s\033[0m\n' \
        "$HOST_NAME" "$(pwd)" "$1"
}

run()   { show_cmd "$*"; "$@"; }                    # show + run, stop on error
runx()  { show_cmd "$*"; "$@" || true; }            # show + run, ignore error
runsh() { show_cmd "$1"; bash -c "$1"; }            # show + run a shell string
runshx(){ show_cmd "$1"; bash -c "$1" || true; }    # same, ignore error

show_file() { run cat "$1"; }

pause() {
    [[ "${PAUSE:-yes}" == "no" ]] && return 0
    echo
    read -r -p "  >> Take your screenshot, then press Enter to continue... " _ || true
}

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

detect_forwarder() {
    # Use the upstream DNS server this machine already uses (not 127.x, not itself)
    local f c
    for f in /run/systemd/resolve/resolv.conf /etc/resolv.conf; do
        [[ -r "$f" ]] || continue
        while read -r c; do
            valid_ip "$c" || continue
            if [[ "$c" == 127.* || "$c" == "$SERVER_IP" ]]; then continue; fi
            echo "$c"
            return 0
        done < <(awk '/^nameserver/ {print $2}' "$f")
    done
    if command -v resolvectl >/dev/null 2>&1; then
        for c in $(resolvectl dns 2>/dev/null | grep -oE '[0-9]+(\.[0-9]+){3}' || true); do
            valid_ip "$c" || continue
            if [[ "$c" == 127.* || "$c" == "$SERVER_IP" ]]; then continue; fi
            echo "$c"
            return 0
        done
    fi
    echo "8.8.8.8"
}

html_escape() {
    sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'
}

strip_tags() {
    sed -e 's/<[^>]*>//g' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'
}

backup() {
    if [[ -f "$1" && ! -f "$1.bak" ]]; then
        run cp -a "$1" "$1.bak"
    fi
    return 0
}

# ------------------------------------------------------------------ inputs ---

echo "=============================================="
echo "  BIND9 + Apache2 HTTPS setup (verbose mode)"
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
[[ -n "${FORWARDER:-}"  ]] || ask FORWARDER  "DNS forwarder (auto-detected)"      "$(detect_forwarder)"
[[ -n "${PAGE_TITLE:-}" ]] || ask PAGE_TITLE "Web page heading"                   "Welcome to $DOMAIN"
[[ -n "${PAGE_TEXT:-}"  ]] || ask PAGE_TEXT  "Web page message"                   "Secured with my own PKI: rootca, subca, serverca."

CERT_DIR="$(clean_input "$CERT_DIR")"
ROOT_CRT="$(clean_input "$ROOT_CRT")"
SUB_CRT="$(clean_input "$SUB_CRT")"
SITE_CRT="$(clean_input "$SITE_CRT")"
SITE_KEY="$(clean_input "$SITE_KEY")"
FORWARDER="$(clean_input "$FORWARDER")"

# The page heading and message are plain text: remove any HTML tags typed in
PAGE_TITLE="$(printf '%s' "$PAGE_TITLE" | strip_tags)"
PAGE_TEXT="$(printf '%s' "$PAGE_TEXT"  | strip_tags)"
[[ -n "$PAGE_TITLE" ]] || PAGE_TITLE="Welcome to $DOMAIN"
[[ -n "$PAGE_TEXT"  ]] || PAGE_TEXT="Secured with my own PKI: rootca, subca, serverca."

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

# --------------------------------------------------- 0. system information ---

step "0/6  System information"

runsh "cat /etc/os-release"
run uname -a
run hostname
runsh "ip -4 addr show"
runsh "ip route"
runsh "date"
pause

# -------------------------------------------------- 1. check certificates ---

step "1/6  Checking certificate files"

cd "$CERT_DIR" 2>/dev/null || die "Folder not found: $CERT_DIR"
run ls -lh "$CERT_DIR"

for f in "$ROOT_PATH" "$SUB_PATH" "$SITE_PATH" "$KEY_PATH"; do
    [[ -s "$f" ]] || die "Missing or empty file: $f (create/export certs in XCA first and copy to $CERT_DIR)"
    ok "found $f"
done

info "Root CA certificate"
run openssl x509 -in "$ROOT_PATH" -noout -subject -issuer -dates -serial -fingerprint -sha256
info "Sub CA certificate"
run openssl x509 -in "$SUB_PATH" -noout -subject -issuer -dates -serial -fingerprint -sha256
info "Website certificate"
run openssl x509 -in "$SITE_PATH" -noout -subject -issuer -dates -serial -fingerprint -sha256

info "Website certificate: Subject Alternative Names"
runshx "openssl x509 -in '$SITE_PATH' -noout -ext subjectAltName"

info "Is the private key encrypted?"
if grep -q "ENCRYPTED" "$KEY_PATH"; then
    die "$KEY_PATH is encrypted. Re-export it from XCA with encryption turned off."
fi
ok "private key is not encrypted"

info "Does the private key match the certificate? (both hashes must be equal)"
runsh "openssl x509 -in '$SITE_PATH' -noout -pubkey | openssl md5"
runsh "openssl pkey -in '$KEY_PATH' -pubout | openssl md5"
CERT_PUB="$(openssl x509 -in "$SITE_PATH" -noout -pubkey | openssl md5)"
KEY_PUB="$(openssl pkey -in "$KEY_PATH" -pubout | openssl md5)"
[[ "$CERT_PUB" == "$KEY_PUB" ]] || die "The private key does not match the website certificate."
ok "private key matches the certificate"

SAN_TEXT="$(openssl x509 -in "$SITE_PATH" -noout -ext subjectAltName 2>/dev/null || true)"
if grep -q "DNS:$DOMAIN" <<< "$SAN_TEXT"; then
    ok "certificate SAN contains DNS:$DOMAIN"
else
    warn "Certificate SAN does not contain DNS:$DOMAIN. Browsers will show a name error."
    warn "Recreate serverca in XCA with SAN DNS:$DOMAIN, DNS:$ZONE, IP:$SERVER_IP and export again."
fi

if ! openssl x509 -in "$SITE_PATH" -noout -checkend 0 >/dev/null; then
    warn "The website certificate has expired. Create a new one in XCA."
fi
pause

# ------------------------------------------------------ 2. install packages ---

step "2/6  Installing packages"

export DEBIAN_FRONTEND=noninteractive
run apt-get update
run apt-get install -y apache2 bind9 dnsutils openssl curl ca-certificates

info "Installed versions"
runsh "apache2 -v"
runsh "named -v"
runsh "openssl version"
runsh "curl --version | head -n 2"
runsh "dpkg -l apache2 bind9 dnsutils openssl curl ca-certificates"
ok "apache2 and bind9 installed"
pause

# ------------------------------------------------------ 3. build full chain ---

step "3/6  Building the certificate chain"

runsh "cat '$SITE_PATH' '$SUB_PATH' > '$CHAIN_PATH'"
run chmod 644 "$CHAIN_PATH"
run chmod 600 "$KEY_PATH"
run ls -lh "$CERT_DIR"
runsh "grep -c 'BEGIN CERTIFICATE' '$CHAIN_PATH'"
info "Verify: serverca -> subca -> rootca"
show_cmd "openssl verify -CAfile $ROOT_PATH -untrusted $SUB_PATH $SITE_PATH"
openssl verify -CAfile "$ROOT_PATH" -untrusted "$SUB_PATH" "$SITE_PATH" \
    || die "Certificate chain verification failed."
ok "fullchain created: $CHAIN_PATH"
pause

# ------------------------------------------------------------ 4. BIND9 DNS ---

step "4/6  Configuring BIND9"

backup /etc/bind/named.conf.options
backup /etc/bind/named.conf.local

info "Writing /etc/bind/named.conf.options"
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
show_file /etc/bind/named.conf.options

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
info "Zone declarations in /etc/bind/named.conf.local"
show_file /etc/bind/named.conf.local

HOST_RECORD=""
if [[ "$LABEL" != "@" && "$LABEL" != "ns" ]]; then
    HOST_RECORD="$LABEL     IN  A      $SERVER_IP"
fi

info "Writing forward zone $ZONE_FILE"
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
show_file "$ZONE_FILE"

info "Writing reverse zone $REV_FILE"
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
show_file "$REV_FILE"

info "Checking the configuration"
run named-checkconf
run named-checkzone "$ZONE" "$ZONE_FILE"
run named-checkzone "$REV_ZONE" "$REV_FILE"

BIND_SVC="bind9"
systemctl cat named.service >/dev/null 2>&1 && BIND_SVC="named"

runx systemctl enable "$BIND_SVC"
run systemctl restart "$BIND_SVC"
sleep 2
runx systemctl status "$BIND_SVC" --no-pager -l
systemctl is-active --quiet "$BIND_SVC" || die "BIND9 failed to start. Check: journalctl -u $BIND_SVC -n 30"
runshx "ss -tulpn | grep ':53 '"
ok "BIND9 is running"
pause

# ------------------------------------------------------- 5. Apache2 HTTPS ---

step "5/6  Configuring Apache2"

T="$(printf '%s' "$PAGE_TITLE" | html_escape)"
M="$(printf '%s' "$PAGE_TEXT"  | html_escape)"

mkdir -p "$WEB_ROOT"
backup "$WEB_ROOT/index.html"

info "Writing the web page $WEB_ROOT/index.html"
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
</body>
</html>
EOF
show_file "$WEB_ROOT/index.html"

ALIAS_LINE=""
[[ -n "$ALIAS" ]] && ALIAS_LINE="ServerAlias $ALIAS"

info "Writing the site configuration $SITE_CONF"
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
show_file "$SITE_CONF"

echo "ServerName $DOMAIN" > /etc/apache2/conf-available/servername.conf
show_file /etc/apache2/conf-available/servername.conf

run a2enconf servername
run a2enmod ssl
run a2ensite "$SHORT-ssl"

run apache2ctl configtest
runx systemctl enable apache2
run systemctl restart apache2
runx systemctl status apache2 --no-pager -l
systemctl is-active --quiet apache2 || die "Apache failed to start. Check: tail -n 30 /var/log/apache2/error.log"
runshx "ss -tulpn | grep -E ':(80|443) '"
runx apache2ctl -S
ok "Apache2 is running"

if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
    run ufw allow 80/tcp
    run ufw allow 443/tcp
    run ufw allow 53/tcp
    run ufw allow 53/udp
    runx ufw status verbose
    ok "firewall: opened ports 80, 443 and 53"
else
    info "UFW firewall is not active, no ports to open"
fi
pause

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

info "DNS forward lookup"
runx dig @127.0.0.1 "$DOMAIN"
info "DNS reverse lookup"
runx dig @127.0.0.1 -x "$SERVER_IP"
pause

info "HTTPS request (full details)"
runshx "curl -v -I --max-time 10 --cacert '$ROOT_PATH' --resolve '$DOMAIN:443:127.0.0.1' 'https://$DOMAIN/' 2>&1"
info "HTTP redirect to HTTPS"
runshx "curl -I --max-time 10 --resolve '$DOMAIN:80:127.0.0.1' 'http://$DOMAIN/'"
info "Page content"
runshx "curl -sS --max-time 10 --cacert '$ROOT_PATH' --resolve '$DOMAIN:443:127.0.0.1' 'https://$DOMAIN/'"
pause

info "TLS certificate chain presented by the server"
runshx "printf '' | openssl s_client -connect 127.0.0.1:443 -servername '$DOMAIN' -CAfile '$ROOT_PATH' -showcerts 2>/dev/null | grep -E '^( [0-9] s:|   i:|Verify return code|subject=|issuer=)'"
runshx "printf '' | openssl s_client -connect 127.0.0.1:443 -servername '$DOMAIN' -CAfile '$ROOT_PATH' 2>/dev/null | grep -E 'Protocol|Cipher|Verify return code'"
pause

info "Final results"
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
     (Or do steps 2 and 3 in PowerShell as Administrator:)
       Add-Content C:\\Windows\\System32\\drivers\\etc\\hosts "$SERVER_IP  $DOMAIN${ALIAS:+ $ALIAS}"
  4. Open: https://$DOMAIN

Backups of replaced files end in .bak (for example /etc/bind/named.conf.options.bak).
EOF
