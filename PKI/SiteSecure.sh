#!/usr/bin/env bash
# =============================================================================
#  Private PKI + HTTPS Website Setup  (interactive, screenshot friendly)
#  OpenSSL + BIND (named) + Apache httpd  -  RHEL / CentOS / Rocky / Alma
#
#  Chain : Root CA  ->  Sub CA  ->  Website certificate
#
#  Usage :  chmod +x Site_Secure_Automation.sh
#           ./Site_Secure_Automation.sh
#
#  The script ASKS you for: domain, server IP, certificate details, DNS,
#  web page text and screenshot mode.  Press ENTER to accept the [default].
#
#  Optional environment variables (they become the defaults of the questions):
#     DOMAIN, SERVER_IP, C, ST, L, O, OU, ROOT_CN, SUB_CN, SITE_DAYS
#     ASK=no          do not ask anything, use defaults / variables
#     STEP_PAUSE=key|5|0   (key = wait for ENTER after each step)
#     FORCE=yes       regenerate every certificate
# =============================================================================

set -Eeuo pipefail
export LC_ALL=C

# -----------------------------------------------------------------------------
# Re-run as root (keeps the environment variables)
# -----------------------------------------------------------------------------
if [[ $EUID -ne 0 ]]; then
    command -v sudo >/dev/null 2>&1 || { echo "Run as root or install sudo."; exit 1; }
    PASS_VARS=(SERVER_IP DOMAIN C ST L O OU ROOT_CN SUB_CN SITE_DAYS KEY_BITS
               DNS_FORWARDER INSTALL_DNS FORCE STEP_PAUSE CLEAR ASK
               HTML_FILE PAGE_TITLE PAGE_TEXT WORK_DIR)
    ARGS=()
    for v in "${PASS_VARS[@]}"; do
        if [[ -n "${!v:-}" ]]; then ARGS+=("$v=${!v}"); fi
    done
    exec sudo env ${ARGS[@]+"${ARGS[@]}"} bash "$0" "$@"
fi

# -----------------------------------------------------------------------------
# Colours / logging / step framework
# -----------------------------------------------------------------------------
if [[ -t 1 ]]; then
    BLUE=$'\033[1;34m'; GREEN=$'\033[1;32m'; RED=$'\033[1;31m'
    YELLOW=$'\033[1;33m'; CYAN=$'\033[1;36m'; BOLD=$'\033[1m'; RESET=$'\033[0m'
else
    BLUE=""; GREEN=""; RED=""; YELLOW=""; CYAN=""; BOLD=""; RESET=""
fi

LOG="/var/log/pki-https-setup.log"
: > "$LOG"

TOTAL_STEPS=11
STEP=0
FAIL_COUNT=0
FAIL_BEFORE=0
STEP_TITLE=""
SUMMARY=()
FAILED_NAMES=()

STEP_PAUSE="${STEP_PAUSE:-}"
CLEAR="${CLEAR:-yes}"
ASK="${ASK:-yes}"
BAR="=============================================================================="
THIN="------------------------------------------------------------------------------"

trap 'echo; printf "%s[ERROR]%s Script stopped at line %s: %s\n" "$RED" "$RESET" "$LINENO" "$BASH_COMMAND" >&2; echo "Last log lines ($LOG):" >&2; tail -n 12 "$LOG" 2>/dev/null | sed "s/^/    /" >&2' ERR

# Is a terminal available for questions?
HAVE_TTY="no"
if { : </dev/tty; } 2>/dev/null; then HAVE_TTY="yes"; fi
if [[ "$HAVE_TTY" == "no" ]]; then ASK="no"; fi

clear_screen() {
    if [[ "$CLEAR" == "yes" && -t 1 ]]; then clear || true; fi
}

banner() {   # banner "TEXT"
    printf '%s%s\n' "$CYAN" "$BAR"
    printf ' %s\n' "$1"
    printf '%s%s\n' "$BAR" "$RESET"
}

begin_step() {
    STEP=$((STEP + 1))
    STEP_TITLE="$1"
    FAIL_BEFORE=$FAIL_COUNT
    clear_screen
    echo
    banner "$(printf 'STEP %d/%d : %s' "$STEP" "$TOTAL_STEPS" "$STEP_TITLE")"
    echo
}

pause_step() {
    case "$STEP_PAUSE" in
        0|no|none) ;;
        key)
            printf '\n   Take your screenshot now, then press ENTER to continue... '
            read -r _ </dev/tty || true
            echo
            ;;
        *)
            if [[ "$STEP_PAUSE" =~ ^[0-9]+$ ]]; then sleep "$STEP_PAUSE"; fi
            ;;
    esac
}

end_step() {
    local status="PASS" colour="$GREEN"
    if (( FAIL_COUNT != FAIL_BEFORE )); then status="FAIL"; colour="$RED"; fi
    SUMMARY+=("$STEP|$STEP_TITLE|$status")
    echo
    printf '%s%s\n' "$colour" "$THIN"
    printf ' STEP %d/%d RESULT : %s  -  %s\n' "$STEP" "$TOTAL_STEPS" "$status" "$STEP_TITLE"
    printf '%s%s\n' "$THIN" "$RESET"
    pause_step
}

info()      { printf '  %-22s : %s\n' "$1" "$2"; }
note()      { printf '  %s\n' "$*"; }
ok_line()   { printf '  %-58s%s[ OK ]%s\n' "$1" "$GREEN" "$RESET"; }
warn_line() { printf '  %-58s%s[WARN]%s\n' "$1" "$YELLOW" "$RESET"; }
fail_line() {
    printf '  %-58s%s[FAIL]%s\n' "$1" "$RED" "$RESET"
    FAIL_COUNT=$((FAIL_COUNT + 1))
    FAILED_NAMES+=("Step $STEP: $1")
}

# indent text read from stdin (used to show command output on screen)
indent() { sed 's/^/      /'; }

# run: must succeed, otherwise the script stops and shows the log
run() {
    local desc="$1"; shift
    printf '  %-58s' "$desc"
    printf '### %s: %s\n' "$desc" "$*" >>"$LOG"
    if "$@" >>"$LOG" 2>&1; then
        printf '%s[ OK ]%s\n' "$GREEN" "$RESET"
    else
        printf '%s[FAIL]%s\n' "$RED" "$RESET"
        echo
        tail -n 15 "$LOG" | sed 's/^/    /'
        exit 1
    fi
}

# check: PASS / FAIL line, never stops the script.
# On FAIL the reason (output of the test) is printed right under the line.
check() {
    local desc="$1"; shift
    local out rc=0
    printf '  %-58s' "$desc"
    out="$("$@" 2>&1)" || rc=$?
    printf '### CHECK %s (rc=%s)\n%s\n' "$desc" "$rc" "$out" >>"$LOG"
    if (( rc == 0 )); then
        printf '%s[PASS]%s\n' "$GREEN" "$RESET"
    else
        printf '%s[FAIL]%s\n' "$RED" "$RESET"
        FAIL_COUNT=$((FAIL_COUNT + 1))
        FAILED_NAMES+=("Step $STEP: $desc")
        printf '%s\n' "$out" | tail -n 5 | cut -c1-90 | sed "s/^/      ${RED}>${RESET} /"
    fi
}

# -----------------------------------------------------------------------------
# Helpers
# -----------------------------------------------------------------------------
detect_ip() {
    local ip
    ip="$(ip -4 route get 1.1.1.1 2>/dev/null |
        awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}' || true)"
    if [[ -z "$ip" ]]; then
        ip="$(ip -o -4 addr show scope global 2>/dev/null |
            awk '$2 !~ /^(docker|br-|veth|virbr|lo)/ {split($4,a,"/"); print a[1]; exit}' || true)"
    fi
    echo "$ip"
}

valid_ip() {
    local ip="$1" a b c d
    [[ "$ip" =~ ^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$ ]] || return 1
    IFS=. read -r a b c d <<< "$ip"
    (( 10#$a <= 255 && 10#$b <= 255 && 10#$c <= 255 && 10#$d <= 255 ))
}

valid_domain() {
    [[ "$1" =~ ^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}$ ]]
}

valid_country()  { [[ "$1" =~ ^[A-Za-z]{2}$ ]]; }
valid_number()   { [[ "$1" =~ ^[0-9]+$ ]] && (( 10#$1 >= 1 && 10#$1 <= 7300 )); }
valid_name()     { [[ "$1" =~ ^[A-Za-z0-9._\ -]+$ ]]; }
valid_yesno()    { [[ "$1" =~ ^(yes|no)$ ]]; }
valid_pause()    { [[ "$1" =~ ^(key|0|[0-9]+)$ ]]; }

html_escape() { sed -e 's/\&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }

restore_ctx() {
    command -v restorecon >/dev/null 2>&1 || return 0
    restorecon -R "$@" || true
}

pkg_present() { rpm -q --whatprovides "$1" >/dev/null 2>&1; }

show_cert() {
    local f="$1" s i a b
    s="$(openssl x509 -in "$f" -noout -subject | sed 's/^subject= *//')"
    i="$(openssl x509 -in "$f" -noout -issuer  | sed 's/^issuer= *//')"
    a="$(openssl x509 -in "$f" -noout -startdate | sed 's/^[^=]*=//')"
    b="$(openssl x509 -in "$f" -noout -enddate   | sed 's/^[^=]*=//')"
    printf '    Subject : %s\n' "$s"
    printf '    Issuer  : %s\n' "$i"
    printf '    Valid   : %s  ->  %s\n' "$a" "$b"
}

subj() {
    local s="/C=$C/ST=$ST/L=$L/O=$O/OU=$OU/CN=$1"
    echo "$s"
}

is_listening() {
    local out
    out="$(ss -ltn 2>/dev/null || true)"
    grep -Eq "[:.]$1[[:space:]]" <<< "$out"
}

# Split the domain into: ZONE, HOST_LABEL, ALIAS
#   abc.com        -> zone abc.com,  host @,   alias www.abc.com
#   www.abc.com    -> zone abc.com,  host www, alias abc.com
#   app.abc.co.in  -> zone abc.co.in, host app
parse_domain() {
    local d="$1" n base=2
    local -a P
    IFS=. read -r -a P <<< "$d"
    n=${#P[@]}
    if (( n >= 3 )) && [[ "${P[n-1]}" =~ ^[a-z]{2}$ ]] &&
       [[ "${P[n-2]}" =~ ^(co|com|org|net|ac|gov|edu|res|nic|ltd)$ ]]; then
        base=3
    fi
    ALIAS=""
    if (( n <= base )); then
        ZONE="$d"; HOST_LABEL="@"; ALIAS="www.$d"
    else
        ZONE="${d#*.}"; HOST_LABEL="${d%%.*}"
        if [[ "$HOST_LABEL" == "www" ]]; then ALIAS="$ZONE"; fi
    fi
}

# ask VAR "Question" "default" [validator] ["hint"]
ask() {
    local __var="$1" label="$2" def="$3" validator="${4:-}" hint="${5:-}" ans
    if [[ "$ASK" != "yes" ]]; then
        printf -v "$__var" '%s' "$def"
        return 0
    fi
    while true; do
        if [[ -n "$hint" ]]; then printf '      %s(%s)%s\n' "$YELLOW" "$hint" "$RESET"; fi
        printf '  %s%-26s%s [%s] : ' "$BOLD" "$label" "$RESET" "$def"
        read -r ans </dev/tty || ans=""
        ans="${ans:-$def}"
        if [[ -z "$validator" ]] || "$validator" "$ans"; then
            printf -v "$__var" '%s' "$ans"
            return 0
        fi
        printf '  %sInvalid value "%s" - please try again.%s\n' "$RED" "$ans" "$RESET"
    done
}

# =============================================================================
# CONFIGURATION  (questions)
# =============================================================================

OWNER="${SUDO_USER:-root}"
OWNER_HOME="$(getent passwd "$OWNER" | cut -d: -f6)"

DEF_DOMAIN="${DOMAIN:-www.example.in}"
DEF_IP="${SERVER_IP:-$(detect_ip)}"
DEF_C="${C:-IN}";  DEF_ST="${ST:-MH}";  DEF_L="${L:-Pune}"
DEF_O="${O:-CDAC}"; DEF_OU="${OU:-ACTS}"
DEF_ROOT="${ROOT_CN:-rootCA11}"; DEF_SUB="${SUB_CN:-subCA11}"
DEF_DAYS="${SITE_DAYS:-365}"
DEF_DNS="${INSTALL_DNS:-yes}"
DEF_FWD="${DNS_FORWARDER:-8.8.8.8}"
DEF_PAGE_T="${PAGE_TITLE:-Welcome}"
DEF_PAGE_M="${PAGE_TEXT:-This website is secured with HTTPS using a private PKI.}"
DEF_PAUSE="${STEP_PAUSE:-key}"

KEY_BITS="${KEY_BITS:-2048}"
ROOT_DAYS=3650
SUB_DAYS=1825
FORCE="${FORCE:-no}"
INSTALL_SSH="yes"
TRUST_ROOT_ON_SERVER="yes"
ADD_LOCAL_HOSTS="yes"
WORK_DIR="${WORK_DIR:-$OWNER_HOME/pKI}"

collect_config() {
    while true; do
        clear_screen
        echo
        banner "SITE SECURE AUTOMATION  -  CONFIGURATION"
        echo
        note "Answer the questions. Press ENTER to accept the value in [ ]."
        echo
        printf '  %s-- Website --%s\n' "$BLUE" "$RESET"
        ask DOMAIN    "Domain name"       "$DEF_DOMAIN" valid_domain "example:  abc.com   or   www.abc.com"
        DOMAIN="${DOMAIN,,}"
        ask SERVER_IP "Server IP address" "$DEF_IP"     valid_ip     "IP of THIS server that Windows will connect to"
        echo
        printf '  %s-- Certificate details --%s\n' "$BLUE" "$RESET"
        ask C         "Country code (2 letters)" "$DEF_C"  valid_country
        C="${C^^}"
        ask ST        "State"             "$DEF_ST"   valid_name
        ask L         "City"              "$DEF_L"    valid_name
        ask O         "Organization"      "$DEF_O"    valid_name
        ask OU        "Department (OU)"   "$DEF_OU"   valid_name
        ask ROOT_CN   "Root CA name"      "$DEF_ROOT" valid_name
        ask SUB_CN    "Sub CA name"       "$DEF_SUB"  valid_name
        ask SITE_DAYS "Website cert validity (days)" "$DEF_DAYS" valid_number
        echo
        printf '  %s-- Services --%s\n' "$BLUE" "$RESET"
        ask INSTALL_DNS "Set up DNS (BIND)? yes/no" "$DEF_DNS" valid_yesno
        if [[ "$INSTALL_DNS" == "yes" ]]; then
            ask DNS_FORWARDER "DNS forwarder IP" "$DEF_FWD" valid_ip "used for names outside your zone"
        else
            DNS_FORWARDER=""
        fi
        echo
        printf '  %s-- Web page --%s\n' "$BLUE" "$RESET"
        ask PAGE_TITLE "Page heading"     "$DEF_PAGE_T"
        ask PAGE_TEXT  "Page text"        "$DEF_PAGE_M"
        echo
        printf '  %s-- Screenshots --%s\n' "$BLUE" "$RESET"
        ask STEP_PAUSE "Pause after step" "$DEF_PAUSE" valid_pause "key = wait for ENTER,  number = seconds,  0 = no pause"

        # ---- review screen ----
        parse_domain "$DOMAIN"
        clear_screen
        echo
        banner "PLEASE REVIEW YOUR ANSWERS"
        echo
        info "Domain"        "$DOMAIN"
        info "DNS zone"      "$ZONE   (host record: $HOST_LABEL)"
        info "Also valid for" "${ALIAS:-none}"
        info "Server IP"     "$SERVER_IP"
        info "Subject"       "C=$C, ST=$ST, L=$L, O=$O, OU=$OU"
        info "Chain"         "$ROOT_CN -> $SUB_CN -> $DOMAIN"
        info "Website cert"  "$SITE_DAYS days"
        info "DNS (BIND)"    "$INSTALL_DNS ${DNS_FORWARDER:+(forwarder $DNS_FORWARDER)}"
        info "Page heading"  "$PAGE_TITLE"
        info "Page text"     "$PAGE_TEXT"
        info "Pause"         "$STEP_PAUSE"
        echo
        if [[ "$ASK" != "yes" ]]; then return 0; fi

        local go
        printf '  %sStart installation?%s  [Y]es / [N]o, re-enter answers / [Q]uit : ' "$BOLD" "$RESET"
        read -r go </dev/tty || go="q"
        case "${go,,}" in
            ""|y|yes) return 0 ;;
            q|quit)   echo "  Cancelled."; exit 0 ;;
            *)
                DEF_DOMAIN="$DOMAIN"; DEF_IP="$SERVER_IP"; DEF_C="$C"; DEF_ST="$ST"
                DEF_L="$L"; DEF_O="$O"; DEF_OU="$OU"; DEF_ROOT="$ROOT_CN"
                DEF_SUB="$SUB_CN"; DEF_DAYS="$SITE_DAYS"; DEF_DNS="$INSTALL_DNS"
                DEF_FWD="${DNS_FORWARDER:-8.8.8.8}"; DEF_PAGE_T="$PAGE_TITLE"
                DEF_PAGE_M="$PAGE_TEXT"; DEF_PAUSE="$STEP_PAUSE"
                ;;
        esac
    done
}

collect_config

# ---- Derived names ----------------------------------------------------------
parse_domain "$DOMAIN"
SHORT="${ZONE%%.*}"
SSL_DIR="/etc/pki/tls/${SHORT}-site"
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
SITE_STAMP="$WEB_DIR/.site_config"

FORCE_SUB="no"
FORCE_SITE="no"

# =============================================================================
# STEP 1: PRE-FLIGHT CHECK
# =============================================================================
begin_step "Pre-flight check and configuration"

if [[ -f /etc/redhat-release ]]; then
    info "Operating system" "$(cat /etc/redhat-release)"
else
    info "Operating system" "unknown (no /etc/redhat-release)"
fi
info "Kernel"      "$(uname -r)"
if command -v getenforce >/dev/null 2>&1; then info "SELinux" "$(getenforce)"; fi
info "Running as"  "$(id -un)  (invoked by: $OWNER)"
info "System time" "$(date '+%Y-%m-%d %H:%M:%S %Z')"
echo
printf '  %s\n' "$THIN"
info "Domain"      "$DOMAIN"
info "Server IP"   "$SERVER_IP"
info "DNS zone"    "$ZONE"
info "Alias (SAN)" "${ALIAS:-none}"
info "Chain"       "$ROOT_CN -> $SUB_CN -> $DOMAIN"
info "Work folder" "$WORK_DIR"
info "Web root"    "$WEB_ROOT"
printf '  %s\n' "$THIN"
echo

if command -v dnf >/dev/null 2>&1; then
    ok_line "dnf package manager found"
else
    fail_line "dnf not found (this script is for RHEL-family systems)"
    exit 1
fi

IFACE="$(ip -o -4 addr show 2>/dev/null |
    awk -v ip="$SERVER_IP" '{split($4,a,"/"); if(a[1]==ip){print $2; exit}}' || true)"
if [[ -z "$IFACE" ]]; then
    warn_line "$SERVER_IP is not on a local interface"
else
    ok_line "IP $SERVER_IP belongs to interface: $IFACE"
fi

if valid_domain "$DOMAIN"; then
    ok_line "Domain name is valid: $DOMAIN"
else
    fail_line "Invalid domain: $DOMAIN"; exit 1
fi

if valid_ip "$SERVER_IP"; then
    ok_line "Server IP is valid: $SERVER_IP"
else
    fail_line "Invalid or missing server IP: '$SERVER_IP' (run again and type the IP)"; exit 1
fi

YEAR="$(date +%Y)"
if (( YEAR >= 2024 )); then
    ok_line "System clock looks sane ($YEAR)"
else
    warn_line "System clock is $YEAR - certificates may look invalid"
fi

end_step

# =============================================================================
# STEP 2: PACKAGES
# =============================================================================
begin_step "Installing packages"

PKGS=(openssl httpd mod_ssl curl ca-certificates policycoreutils)
if [[ "$INSTALL_DNS" == "yes" ]]; then PKGS+=(bind bind-utils); fi
if [[ "$INSTALL_SSH" == "yes" ]]; then PKGS+=(openssh-server); fi

MISSING=()
for p in "${PKGS[@]}"; do
    if ! pkg_present "$p"; then MISSING+=("$p"); fi
done

if (( ${#MISSING[@]} > 0 )); then
    note "Installing: ${MISSING[*]}"
    note "(full dnf output is saved in $LOG)"
    echo
    run "dnf install (this can take a minute)" dnf install -y -q "${MISSING[@]}"
else
    ok_line "All required packages are already installed"
fi

echo
printf '  %-24s %s\n' "PACKAGE" "VERSION"
printf '  %s\n' "$THIN"
for p in "${PKGS[@]}"; do
    if pkg_present "$p"; then
        VER="$(rpm -q --whatprovides --qf '%{NAME}-%{VERSION}-%{RELEASE}\n' "$p" 2>/dev/null | head -n1 || true)"
        printf '  %-24s %s%s%s\n' "$p" "$GREEN" "$VER" "$RESET"
    else
        printf '  %-24s %sMISSING%s\n' "$p" "$RED" "$RESET"
        FAIL_COUNT=$((FAIL_COUNT + 1)); FAILED_NAMES+=("Step $STEP: package $p missing")
    fi
done

end_step

# =============================================================================
# STEP 3: DIRECTORIES
# =============================================================================
begin_step "Creating PKI directories"

for d in rootca subca web; do
    mkdir -p "$WORK_DIR/$d"/{certs,csr,private}
done
mkdir -p "$CLIENT_DIR"
chmod 700 "$ROOT_DIR/private" "$SUB_DIR/private" "$WEB_DIR/private"

ok_line "Created $WORK_DIR"
echo
find "$WORK_DIR" -maxdepth 2 -type d | sort | sed "s|^$WORK_DIR|pKI|; s/^/    /"
echo
ok_line "Private key folders are chmod 700"

end_step

# =============================================================================
# STEP 4: ROOT CA
# =============================================================================
begin_step "Generating Root CA"

if [[ ! -f "$ROOT_CRT" || ! -f "$ROOT_KEY" || "$FORCE" == "yes" ]]; then
    cat > "$ROOT_DIR/root_ext.cnf" <<EOF
basicConstraints     = critical,CA:TRUE
keyUsage             = critical,keyCertSign,cRLSign
subjectKeyIdentifier = hash
EOF
    run "Generate Root CA private key ($KEY_BITS bit)" openssl genrsa -out "$ROOT_KEY" "$KEY_BITS"
    chmod 600 "$ROOT_KEY"
    run "Create Root CA certificate request" \
        openssl req -new -key "$ROOT_KEY" -subj "$(subj "$ROOT_CN")" -out "$ROOT_DIR/csr/$ROOT_CN.csr"
    run "Self-sign Root CA certificate ($ROOT_DAYS days)" \
        openssl x509 -req -in "$ROOT_DIR/csr/$ROOT_CN.csr" -signkey "$ROOT_KEY" -sha256 \
            -days "$ROOT_DAYS" -extfile "$ROOT_DIR/root_ext.cnf" -out "$ROOT_CRT"
    FORCE_SUB="yes"
else
    ok_line "Root CA already exists - reusing"
fi

echo
note "Root CA certificate: $ROOT_CRT"
show_cert "$ROOT_CRT"

end_step

# =============================================================================
# STEP 5: SUB CA
# =============================================================================
begin_step "Generating Subordinate CA"

if [[ ! -f "$SUB_CRT" || ! -f "$SUB_KEY" || "$FORCE" == "yes" || "$FORCE_SUB" == "yes" ]]; then
    cat > "$SUB_DIR/subca_ext.cnf" <<EOF
basicConstraints=critical,CA:TRUE,pathlen:0
keyUsage=critical,keyCertSign,cRLSign
subjectKeyIdentifier=hash
authorityKeyIdentifier=keyid,issuer
EOF
    run "Generate Sub CA private key ($KEY_BITS bit)" openssl genrsa -out "$SUB_KEY" "$KEY_BITS"
    chmod 600 "$SUB_KEY"
    run "Create Sub CA certificate request (CSR)" \
        openssl req -new -key "$SUB_KEY" -subj "$(subj "$SUB_CN")" -out "$SUB_CSR"
    run "Sign Sub CA certificate with Root CA ($SUB_DAYS days)" \
        openssl x509 -req -in "$SUB_CSR" -CA "$ROOT_CRT" -CAkey "$ROOT_KEY" -CAcreateserial \
            -out "$SUB_CRT" -days "$SUB_DAYS" -sha256 -extfile "$SUB_DIR/subca_ext.cnf"
    FORCE_SITE="yes"
else
    ok_line "Sub CA already exists - reusing"
fi

check "Sub CA verifies against Root CA" openssl verify -CAfile "$ROOT_CRT" "$SUB_CRT"

echo
note "Sub CA certificate: $SUB_CRT"
show_cert "$SUB_CRT"

end_step

# =============================================================================
# STEP 6: WEBSITE CERTIFICATE
# =============================================================================
begin_step "Generating website certificate"

SITE_ID="$DOMAIN|$ALIAS|$SERVER_IP|$SITE_DAYS|$SUB_CN"
if [[ -f "$SITE_CRT" && "$FORCE_SITE" != "yes" ]]; then
    if [[ ! -f "$SITE_STAMP" || "$(cat "$SITE_STAMP")" != "$SITE_ID" ]]; then
        warn_line "Existing certificate is for different settings - regenerating"
        FORCE_SITE="yes"
    fi
fi

if [[ ! -f "$SITE_CRT" || ! -f "$SITE_KEY" || "$FORCE" == "yes" || "$FORCE_SITE" == "yes" ]]; then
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
        if [[ -n "$ALIAS" ]]; then echo "DNS.2=$ALIAS"; fi
        echo "IP.1=$SERVER_IP"
    } > "$WEB_DIR/server_ext.cnf"

    run "Generate website private key ($KEY_BITS bit)" openssl genrsa -out "$SITE_KEY" "$KEY_BITS"
    chmod 600 "$SITE_KEY"
    run "Create website certificate request (CSR)" \
        openssl req -new -key "$SITE_KEY" -subj "$(subj "$DOMAIN")" -out "$SITE_CSR"
    run "Sign website certificate with Sub CA ($SITE_DAYS days)" \
        openssl x509 -req -in "$SITE_CSR" -CA "$SUB_CRT" -CAkey "$SUB_KEY" -CAcreateserial \
            -out "$SITE_CRT" -days "$SITE_DAYS" -sha256 -extfile "$WEB_DIR/server_ext.cnf"
    printf '%s' "$SITE_ID" > "$SITE_STAMP"
else
    ok_line "Website certificate already exists - reusing"
fi

cat "$SITE_CRT" "$SUB_CRT" > "$FULLCHAIN"
ok_line "Full chain built (server cert + Sub CA)"

echo
note "Website certificate: $SITE_CRT"
show_cert "$SITE_CRT"
printf '    SAN     : '
openssl x509 -in "$SITE_CRT" -noout -ext subjectAltName 2>/dev/null | tail -n 1 | sed 's/^ *//' || true

echo
check "Chain valid: Root -> Sub CA -> website" \
    openssl verify -CAfile "$ROOT_CRT" -untrusted "$SUB_CRT" "$SITE_CRT"
t_checkname() {   # t_checkname -checkhost|-checkip value
    local out
    out="$(openssl x509 -in "$SITE_CRT" -noout "$1" "$2" 2>&1)" || true
    echo "$out"
    grep -q 'does match' <<< "$out"
}
check "Certificate matches hostname $DOMAIN" t_checkname -checkhost "$DOMAIN"
check "Certificate matches IP $SERVER_IP"    t_checkname -checkip "$SERVER_IP"

end_step

# =============================================================================
# STEP 7: DNS (BIND)
# =============================================================================
begin_step "Configuring DNS (BIND)"

if [[ "$INSTALL_DNS" == "yes" ]]; then
    ZONE_FILE_NAME="db.$ZONE"
    ZONE_FILE="/var/named/$ZONE_FILE_NAME"
    SERIAL="$(date +%Y%m%d%H)"

    {
        echo "\$TTL    604800"
        echo "@   IN  SOA ns.$ZONE. root.$ZONE. ("
        echo "            $SERIAL     ; Serial"
        echo "            604800      ; Refresh"
        echo "            86400       ; Retry"
        echo "            2419200     ; Expire"
        echo "            604800 )    ; Negative Cache TTL"
        echo ";"
        echo "@    IN  NS   ns.$ZONE."
        echo "@    IN  A    $SERVER_IP"
        echo "ns   IN  A    $SERVER_IP"
        if [[ "$HOST_LABEL" == "@" ]]; then
            echo "www  IN  A    $SERVER_IP"
        elif [[ "$HOST_LABEL" != "ns" ]]; then
            echo "$HOST_LABEL  IN  A    $SERVER_IP"
        fi
    } > "$ZONE_FILE"

    chown root:named "$ZONE_FILE"
    chmod 640 "$ZONE_FILE"
    restore_ctx "$ZONE_FILE"
    ok_line "Zone file written: $ZONE_FILE"
    echo
    sed 's/^/      | /' "$ZONE_FILE"
    echo

    if [[ ! -f /etc/named.conf.orig ]]; then cp /etc/named.conf /etc/named.conf.orig; fi

    sed -i -E 's/listen-on port 53 \{[^}]+\};/listen-on port 53 { any; };/' /etc/named.conf
    sed -i -E 's/allow-query[[:space:]]+\{[^}]+\};/allow-query { any; };/' /etc/named.conf

    if [[ -n "$DNS_FORWARDER" ]] && ! grep -q 'forwarders' /etc/named.conf; then
        sed -i -E "0,/options[[:space:]]*\{/s//options {\n\tforwarders { $DNS_FORWARDER; };/" /etc/named.conf
    fi

    if ! grep -q "zone \"$ZONE\"" /etc/named.conf; then
        cat >> /etc/named.conf <<EOF

zone "$ZONE" {
    type master;
    file "$ZONE_FILE_NAME";
};
EOF
    fi
    ok_line "/etc/named.conf updated (zone $ZONE)"

    run "named-checkconf" named-checkconf
    run "named-checkzone $ZONE" named-checkzone "$ZONE" "$ZONE_FILE"
    run "Enable named at boot" systemctl enable named
    run "Restart named" systemctl restart named

    DIG=""
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        DIG="$(dig @127.0.0.1 "$DOMAIN" A +short +time=2 +tries=1 2>/dev/null | head -n1 || true)"
        if [[ "$DIG" == "$SERVER_IP" ]]; then break; fi
        sleep 1
    done

    echo
    if [[ "$DIG" == "$SERVER_IP" ]]; then
        printf '  %-58s%s[PASS]%s\n' "DNS: $DOMAIN -> $DIG" "$GREEN" "$RESET"
    else
        fail_line "DNS returned '${DIG:-nothing}', expected $SERVER_IP"
    fi
    check "named is listening on port 53" is_listening 53
else
    note "DNS setup skipped (you chose: no)"
fi

end_step

# =============================================================================
# STEP 8: APACHE + FIREWALL
# =============================================================================
begin_step "Configuring Apache HTTPS and firewall"

mkdir -p "$SSL_DIR" "$WEB_ROOT"
cp "$FULLCHAIN" "$SSL_DIR/fullchain.crt"
cp "$SITE_KEY"  "$SSL_DIR/$SHORT.key"
chown root:root "$SSL_DIR/fullchain.crt" "$SSL_DIR/$SHORT.key"
chmod 644 "$SSL_DIR/fullchain.crt"
chmod 600 "$SSL_DIR/$SHORT.key"
restore_ctx "$SSL_DIR"
ok_line "Certificate files installed in $SSL_DIR"

if [[ -n "${HTML_FILE:-}" && -f "$HTML_FILE" ]]; then
    cp "$HTML_FILE" "$WEB_ROOT/index.html"
else
    T="$(printf '%s' "$PAGE_TITLE" | html_escape)"
    M="$(printf '%s' "$PAGE_TEXT" | html_escape)"
    cat > "$WEB_ROOT/index.html" <<EOF
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${T}</title>
<style>
body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;
font-family:system-ui,Segoe UI,Arial,sans-serif;background:#0f172a;color:#e2e8f0}
.card{max-width:640px;padding:40px 48px;border-radius:14px;background:#1e293b;
box-shadow:0 10px 30px rgba(0,0,0,.4);text-align:center}
h1{margin:0 0 12px;font-size:2rem}
p{margin:6px 0;color:#94a3b8}
.chain{margin-top:22px;font-family:monospace;color:#4ade80}
</style>
</head>
<body>
<div class="card">
<h1>${T}</h1>
<p>${M}</p>
<p class="chain">${ROOT_CN} &rarr; ${SUB_CN} &rarr; ${DOMAIN}</p>
</div>
</body>
</html>
EOF
fi
chmod -R a+rX "$WEB_ROOT"
restore_ctx "$WEB_ROOT"
ok_line "Website page written: $WEB_ROOT/index.html"

# Start from the pristine mod_ssl config, then remove its default :443 VirtualHost
if [[ -f /etc/httpd/conf.d/ssl.conf ]]; then
    if [[ ! -f /etc/httpd/ssl.conf.orig ]]; then
        cp /etc/httpd/conf.d/ssl.conf /etc/httpd/ssl.conf.orig
    else
        cp /etc/httpd/ssl.conf.orig /etc/httpd/conf.d/ssl.conf
    fi
    if grep -qiE '^[[:space:]]*<VirtualHost[[:space:]]+_default_:443>' /etc/httpd/conf.d/ssl.conf; then
        sed -i -E '/^[[:space:]]*<VirtualHost[[:space:]]+_default_:443>/I,/^[[:space:]]*<\/VirtualHost>/Id' \
            /etc/httpd/conf.d/ssl.conf
        ok_line "Default mod_ssl VirtualHost removed (backup kept)"
    fi
    # a global "SSLEngine on" would turn port 80 into an SSL port (HTTP 400)
    sed -i -E 's/^([[:space:]]*)SSLEngine[[:space:]]+on/\1# SSLEngine on (disabled by setup script)/I' \
        /etc/httpd/conf.d/ssl.conf
fi

LISTEN_LINE=""
if ! grep -qE '^[[:space:]]*Listen[[:space:]]+443' /etc/httpd/conf.d/ssl.conf /etc/httpd/conf/httpd.conf 2>/dev/null; then
    LISTEN_LINE="Listen 443 https"
fi

ALIAS_LINE=""
if [[ -n "$ALIAS" ]]; then ALIAS_LINE="ServerAlias $ALIAS"; fi

# Remove vhost files left by earlier runs of this script (other domains),
# otherwise an old *:80 / *:443 virtual host can answer instead of this one.
STALE="$(ls /etc/httpd/conf.d/00-*-ssl.conf /etc/httpd/conf.d/*-ssl.conf 2>/dev/null | grep -v '/ssl.conf$' || true)"
if [[ -n "$STALE" ]]; then
    while read -r f; do
        [[ -n "$f" ]] || continue
        mkdir -p /etc/httpd/old-vhosts
        mv -f "$f" "/etc/httpd/old-vhosts/$(basename "$f").bak"
        warn_line "Old vhost moved away: $(basename "$f")"
    done <<< "$STALE"
fi

cat > "/etc/httpd/conf.d/00-$SHORT-ssl.conf" <<EOF
ServerName $DOMAIN
$LISTEN_LINE
<VirtualHost *:80>
    ServerName $DOMAIN
    $ALIAS_LINE
    SSLEngine off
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

    <Directory $WEB_ROOT>
        Require all granted
    </Directory>

    ErrorLog  logs/$SHORT-error.log
    CustomLog logs/$SHORT-access.log combined
</VirtualHost>
EOF
ok_line "Virtual host written: 00-$SHORT-ssl.conf"
echo
grep -v '^[[:space:]]*$' "/etc/httpd/conf.d/00-$SHORT-ssl.conf" | sed 's/^/      | /'
echo

run "Apache configuration test (httpd -t)" httpd -t
echo
note "Apache virtual hosts (httpd -S):"
httpd -S 2>&1 | grep -E 'namevhost|:80|:443|port' | head -n 8 | cut -c1-90 | sed 's/^/      | /' || true
echo
run "Enable httpd at boot" systemctl enable httpd
run "Restart httpd" systemctl restart httpd

echo
check "Apache is listening on port 80"  is_listening 80
check "Apache is listening on port 443" is_listening 443

echo
if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    run "firewalld: allow http"  firewall-cmd --permanent --add-service=http
    run "firewalld: allow https" firewall-cmd --permanent --add-service=https
    if [[ "$INSTALL_DNS" == "yes" ]]; then run "firewalld: allow dns" firewall-cmd --permanent --add-service=dns; fi
    if [[ "$INSTALL_SSH" == "yes" ]]; then run "firewalld: allow ssh" firewall-cmd --permanent --add-service=ssh; fi
    run "firewalld: reload" firewall-cmd --reload
else
    warn_line "firewalld not running - no firewall changes"
fi

if [[ "$INSTALL_SSH" == "yes" ]]; then
    run "Enable and start sshd" systemctl enable --now sshd
fi

end_step

# =============================================================================
# STEP 9: TRUST ROOT CA + HOSTS
# =============================================================================
begin_step "Trusting Root CA on this server"

if [[ "$TRUST_ROOT_ON_SERVER" == "yes" ]]; then
    run "Copy Root CA to system trust anchors" cp "$ROOT_CRT" "/etc/pki/ca-trust/source/anchors/$ROOT_CN.crt"
    run "update-ca-trust" update-ca-trust
fi

if [[ "$ADD_LOCAL_HOSTS" == "yes" ]]; then
    sed -i "/[[:space:]]${DOMAIN//./\\.}\([[:space:]]\|\$\)/d" /etc/hosts
    echo "$SERVER_IP   $DOMAIN ${ALIAS}" >> /etc/hosts
    ok_line "/etc/hosts entry written for $DOMAIN"
fi

echo
note "Current /etc/hosts entry:"
grep -E "[[:space:]]${DOMAIN//./\\.}([[:space:]]|$)" /etc/hosts | head -n 1 | sed 's/^/    /' || true

end_step

# =============================================================================
# STEP 10: WINDOWS CLIENT FILES
# =============================================================================
begin_step "Preparing Windows client files"

cp "$ROOT_CRT" "$CLIENT_DIR/$ROOT_CN.crt"

NAMES="$DOMAIN"
if [[ -n "$ALIAS" ]]; then NAMES="$DOMAIN $ALIAS"; fi

cat > "$CLIENT_DIR/windows_setup.ps1" <<'EOF'
# Run PowerShell AS ADMINISTRATOR
$ErrorActionPreference = "Stop"

$ip     = "@@IP@@"
$names  = "@@NAMES@@"
$domain = "@@DOMAIN@@"
$crt    = Join-Path $PSScriptRoot "@@ROOT@@.crt"

certutil -addstore -f Root $crt | Out-Null
Write-Host "Root CA imported into Trusted Root Certification Authorities."

$hosts = "$env:SystemRoot\System32\drivers\etc\hosts"
$old = Get-Content $hosts | Where-Object { $_ -notmatch [regex]::Escape($domain) }
Set-Content -Path $hosts -Value $old
Add-Content -Path $hosts -Value "$ip   $names"
Write-Host "Hosts entry written: $ip $names"

ipconfig /flushdns | Out-Null
Write-Host "Done. Restart your browser and open https://$domain"
EOF

sed -i "s|@@IP@@|$SERVER_IP|; s|@@NAMES@@|$NAMES|; s|@@DOMAIN@@|$DOMAIN|; s|@@ROOT@@|$ROOT_CN|" \
    "$CLIENT_DIR/windows_setup.ps1"

chown -R "$OWNER:" "$WORK_DIR" 2>/dev/null || true
chmod 700 "$ROOT_DIR/private" "$SUB_DIR/private" "$WEB_DIR/private"
chmod 644 "$ROOT_CRT" "$SUB_CRT" "$SITE_CRT" "$FULLCHAIN" 2>/dev/null || true

ok_line "Created $ROOT_CN.crt (public certificate only)"
ok_line "Created windows_setup.ps1"
ok_line "Folder owner set to $OWNER"
echo
note "Client folder: $CLIENT_DIR"
ls -l "$CLIENT_DIR" | tail -n +2 | awk '{printf "    %-11s %6s  %s\n", $1, $5, $9}'
echo
note "Private .key files are NOT in this folder."

end_step

# =============================================================================
# STEP 11: VALIDATION
# =============================================================================
begin_step "Validating the finished setup"

t_key_match() {
    local a b
    a="$(openssl x509 -in "$SITE_CRT" -noout -pubkey | openssl sha256)" || return 1
    b="$(openssl pkey -in "$SITE_KEY" -pubout | openssl sha256)" || return 1
    if [[ "$a" == "$b" ]]; then echo "keys match"; return 0; fi
    echo "Private key does NOT match the certificate"; return 1
}

t_service() {   # t_service name
    if systemctl is-active --quiet "$1"; then echo "$1 is active"; return 0; fi
    echo "$1 is NOT running. Check: systemctl status $1  and  journalctl -xeu $1"
    return 1
}

t_tls_verify() {
    local out line
    out="$(openssl s_client -connect "127.0.0.1:443" -servername "$DOMAIN" \
            -CAfile "$ROOT_CRT" </dev/null 2>&1 || true)"
    line="$(grep -E 'Verify return code|Verification' <<< "$out" | head -n 2 || true)"
    echo "${line:-no TLS answer from 127.0.0.1:443}"
    grep -q 'Verify return code: 0 (ok)' <<< "$out"
}

# t_http EXPECTED_CODE curl-args...
t_http() {
    local want="$1" out code; shift
    out="$(curl -sS --noproxy '*' --max-time 10 -o /dev/null -w 'HTTP_CODE=%{http_code}' "$@" 2>&1 || true)"
    code="${out##*HTTP_CODE=}"
    if [[ "$code" == "$want" ]]; then echo "HTTP $code"; return 0; fi
    echo "expected HTTP $want, got: ${out}"
    return 1
}

t_https_cacert() { t_http 200 --resolve "$DOMAIN:443:127.0.0.1" --cacert "$ROOT_CRT" "https://$DOMAIN/"; }
t_https_system() { t_http 200 --resolve "$DOMAIN:443:127.0.0.1" "https://$DOMAIN/"; }
t_https_ip()     { t_http 200 --cacert "$ROOT_CRT" --resolve "$DOMAIN:443:$SERVER_IP" "https://$DOMAIN/"; }
t_redirect() {
    local out code loc
    out="$(curl -sS -i --noproxy '*' --max-time 10 --resolve "$DOMAIN:80:127.0.0.1" \
            "http://$DOMAIN/" 2>&1 || true)"
    code="$(head -n1 <<< "$out" | awk '{print $2}')"
    loc="$(grep -i '^Location:' <<< "$out" | tr -d '\r' | head -n1 || true)"
    if [[ "$code" =~ ^(301|302|307|308)$ ]]; then
        echo "HTTP $code  ${loc}"; return 0
    fi
    echo "expected a redirect, got: $(head -n1 <<< "$out" | tr -d '\r')"
    echo "reason: $(sed -e 's/<[^>]*>/ /g' <<< "$out" | tr -s ' \n\r' ' ' | grep -oiE "(speaking plain HTTP[^.]*|Reason:[^.]*)" | head -n1)"
    echo "SSLEngine lines: $(grep -rniE '^[[:space:]]*SSLEngine' /etc/httpd/conf /etc/httpd/conf.d 2>/dev/null | cut -d: -f1,2,3 | tr '\n' ' ')"
    echo "port 80 owner: $(ss -ltnp 2>/dev/null | awk '$4 ~ /:80$/ {print $NF; exit}')"
    echo "vhosts: $(httpd -S 2>&1 | grep -E 'port 80' | head -n 3 | tr '\n' ' ')"
    return 1
}

t_dns_server() {
    local r
    r="$(dig @"$SERVER_IP" "$DOMAIN" A +short +time=2 +tries=1 2>&1 | head -n1 || true)"
    if [[ "$r" == "$SERVER_IP" ]]; then echo "$DOMAIN -> $r"; return 0; fi
    echo "DNS answered '${r:-nothing}', expected $SERVER_IP"; return 1
}

check "Private key matches certificate"        t_key_match
check "httpd service is running"               t_service httpd
if [[ "$INSTALL_DNS" == "yes" ]]; then
    check "named service is running"           t_service named
    check "DNS answers on $SERVER_IP"          t_dns_server
fi
check "TLS handshake verifies (openssl s_client)" t_tls_verify
check "HTTPS returns 200 (using Root CA file)" t_https_cacert
check "HTTPS returns 200 (via server IP)"      t_https_ip
if [[ "$TRUST_ROOT_ON_SERVER" == "yes" ]]; then
    check "HTTPS returns 200 (system trust)"   t_https_system
fi
check "HTTP redirects to HTTPS (301)"          t_redirect

echo
note "Certificate chain presented by the server:"
CHAIN_OUT="$(openssl s_client -connect 127.0.0.1:443 -servername "$DOMAIN" -showcerts </dev/null 2>/dev/null || true)"
grep -E '^ *[0-9]+ s:| i:' <<< "$CHAIN_OUT" | cut -c1-76 | sed 's/^/    /' || true
echo
note "Negotiated TLS:"
grep -E '^New,|Protocol *:' <<< "$CHAIN_OUT" | head -n 2 | sed 's/^/    /' || true
echo
note "HTTPS response headers:"
curl -sSI --noproxy '*' --max-time 10 --resolve "$DOMAIN:443:127.0.0.1" --cacert "$ROOT_CRT" "https://$DOMAIN/" 2>&1 |
    head -n 4 | tr -d '\r' | sed 's/^/    /' || true

end_step

# =============================================================================
# FINAL SUMMARY
# =============================================================================
clear_screen
echo
banner "INSTALLATION SUMMARY"
echo

for row in "${SUMMARY[@]}"; do
    IFS='|' read -r n title st <<< "$row"
    if [[ "$st" == "PASS" ]]; then
        printf '  %2s/%s  %-46s %s[PASS]%s\n' "$n" "$TOTAL_STEPS" "$title" "$GREEN" "$RESET"
    else
        printf '  %2s/%s  %-46s %s[FAIL]%s\n' "$n" "$TOTAL_STEPS" "$title" "$RED" "$RESET"
    fi
done

echo
if (( FAIL_COUNT == 0 )); then
    printf '%s  ALL DONE - SERVER SIDE IS WORKING%s\n' "$GREEN" "$RESET"
else
    printf '%s  FINISHED WITH %d FAILED CHECK(S):%s\n' "$YELLOW" "$FAIL_COUNT" "$RESET"
    for f in "${FAILED_NAMES[@]}"; do printf '    %s- %s%s\n' "$RED" "$f" "$RESET"; done
    printf '  Details: %s\n' "$LOG"
fi

echo
printf '  %s\n' "$THIN"
info "Website"      "https://$DOMAIN"
info "Server IP"    "$SERVER_IP"
info "Root CA"      "$ROOT_CRT"
info "Website cert" "$SITE_CRT"
info "Web root"     "$WEB_ROOT"
info "Client folder" "$CLIENT_DIR"
info "Log file"     "$LOG"
printf '  %s\n' "$THIN"

cat <<EOF

  NEXT - ON WINDOWS
  1) Copy the two client files from this server:
       scp $OWNER@$SERVER_IP:$CLIENT_DIR/$ROOT_CN.crt .
       scp $OWNER@$SERVER_IP:$CLIENT_DIR/windows_setup.ps1 .
  2) Open PowerShell AS ADMINISTRATOR in that folder and run:
       powershell -ExecutionPolicy Bypass -File .\\windows_setup.ps1
  3) Restart the browser and open  https://$DOMAIN

  LINUX DESKTOP / FIREFOX
     Settings -> Privacy & Security -> View Certificates -> Authorities
     -> Import $ROOT_CRT -> tick "Trust this CA to identify websites"

  NOTES
  - VM networking must be Bridged so Windows can reach this server.
  - Only the Root CA .crt goes to Windows. NEVER copy .key files.
  - Edit the site: $WEB_ROOT/index.html
    (then: sudo restorecon -Rv $WEB_ROOT)
  - Site certificate validity: $SITE_DAYS days.

EOF

exit $(( FAIL_COUNT > 0 ? 1 : 0 ))
