#!/usr/bin/env bash
# snort-setup.sh - Snort 2.9.20 installer/configurator for RHEL-family (Rocky/Alma/RHEL 9)
# Usage: sudo bash snort-setup.sh [interface] [home_net_cidr]
set -euo pipefail

[[ $EUID -eq 0 ]] || { echo "Run as root: sudo bash $0"; exit 1; }

SNORT_RPM="snort-2.9.20-1.f35.x86_64.rpm"
SNORT_URL="https://www.snort.org/downloads/snort/${SNORT_RPM}"
CONF="/etc/snort/snort.conf"
RULES_DIR="/etc/snort/rules"

log() { echo -e "\n\033[1;32m[+] $*\033[0m"; }
warn() { echo -e "\033[1;33m[!] $*\033[0m"; }

# ---------- 1. Detect network settings ----------
IFACE="${1:-$(ip route show default | awk '/default/ {print $5; exit}')}"
[[ -n "$IFACE" ]] || { echo "Could not detect interface. Pass it as arg 1."; exit 1; }
HOME_NET="${2:-$(ip -o -4 route show dev "$IFACE" scope link | awk '{print $1; exit}')}"
[[ -n "$HOME_NET" ]] || { echo "Could not detect subnet. Pass it as arg 2 (e.g. 192.168.1.0/24)."; exit 1; }
log "Interface: $IFACE | HOME_NET: $HOME_NET"

# ---------- 2. Packages ----------
log "Installing dependencies"
dnf update -y
dnf install -y epel-release
dnf config-manager --set-enabled crb
dnf install -y gcc gcc-c++ libnetfilter_queue-devel git flex bison zlib zlib-devel \
    pcre pcre-devel libdnet libdnet-devel libnghttp2 wget xz-devel

# ---------- 3. Install Snort ----------
if ! command -v snort >/dev/null 2>&1; then
    log "Downloading and installing Snort"
    cd /root
    [[ -f "$SNORT_RPM" ]] || wget "$SNORT_URL"
    dnf localinstall -y "./$SNORT_RPM"
else
    log "Snort already installed, skipping download"
fi

# libdnet symlink (only if missing)
if [[ ! -e /usr/lib64/libdnet.1 ]]; then
    REAL_DNET=$(ls /usr/lib64/libdnet.so.1.* 2>/dev/null | head -1 || true)
    if [[ -n "$REAL_DNET" ]]; then
        ln -s "$REAL_DNET" /usr/lib64/libdnet.1
        log "Linked $REAL_DNET -> /usr/lib64/libdnet.1"
    else
        warn "libdnet shared library not found in /usr/lib64"
    fi
fi

snort -V

# ---------- 4. Users, dirs, rule files ----------
getent group snort >/dev/null || groupadd -r snort
getent passwd snort >/dev/null || useradd -r -g snort -s /sbin/nologin snort

mkdir -p "$RULES_DIR" /etc/snort/so_rules /etc/snort/preproc_rules \
         /usr/local/lib/snort_dynamicrules /var/log/snort
touch "$RULES_DIR"/{white_list.rules,black_list.rules,local.rules}
chown -R snort:snort /usr/local/lib/snort_dynamicrules /var/log/snort

# ---------- 5. Configure snort.conf (analyze + edit) ----------
[[ -f "$CONF" ]] || { echo "$CONF not found - RPM install problem"; exit 1; }
cp -n "$CONF" "${CONF}.orig"
cp "$CONF" "${CONF}.bak.$(date +%s)"
log "Configuring $CONF"

set_line() {  # set_line <regex-of-existing-line> <new-line>
    if grep -qE "$1" "$CONF"; then
        sed -i -E "s|$1.*|$2|" "$CONF"
    else
        echo "$2" >> "$CONF"
    fi
}

set_line '^ipvar HOME_NET '          "ipvar HOME_NET $HOME_NET"
set_line '^ipvar EXTERNAL_NET '      'ipvar EXTERNAL_NET !$HOME_NET'
set_line '^var RULE_PATH '           'var RULE_PATH /etc/snort/rules'
set_line '^var SO_RULE_PATH '        'var SO_RULE_PATH /etc/snort/so_rules'
set_line '^var PREPROC_RULE_PATH '   'var PREPROC_RULE_PATH /etc/snort/preproc_rules'
set_line '^var WHITE_LIST_PATH '     'var WHITE_LIST_PATH /etc/snort/rules'
set_line '^var BLACK_LIST_PATH '     'var BLACK_LIST_PATH /etc/snort/rules'

# unified2 output: enable if no active line exists
if ! grep -qE '^output unified2' "$CONF"; then
    echo 'output unified2: filename snort.log, limit 128' >> "$CONF"
fi

# local.rules include: enable if no active line exists
if ! grep -qE '^include \$RULE_PATH/local\.rules' "$CONF"; then
    echo 'include $RULE_PATH/local.rules' >> "$CONF"
fi

# Comment out includes whose rule file doesn't exist (common cause of -T failure)
while IFS= read -r line; do
    f=$(echo "$line" | sed -E 's|^include \$RULE_PATH/||')
    if [[ ! -f "$RULES_DIR/$f" ]]; then
        warn "Missing rule file $f - commenting out its include"
        sed -i "s|^include \\\$RULE_PATH/${f}\$|# include \$RULE_PATH/${f}|" "$CONF"
    fi
done < <(grep -E '^include \$RULE_PATH/.+\.rules' "$CONF" || true)

# ---------- 6. Test rule ----------
TEST_RULE='alert icmp $HOME_NET any -> $EXTERNAL_NET any (msg:"Ping from LAN"; sid:1000001; rev:001;)'
grep -qF 'sid:1000001;' "$RULES_DIR/local.rules" || echo "$TEST_RULE" >> "$RULES_DIR/local.rules"

# ---------- 7. SELinux ----------
if command -v getenforce >/dev/null && [[ "$(getenforce)" == "Enforcing" ]]; then
    warn "SELinux is Enforcing - setting to permissive (now and after reboot)"
    setenforce 0
    sed -i 's/^SELINUX=enforcing/SELINUX=permissive/' /etc/selinux/config
fi

# ---------- 8. Validate config ----------
log "Validating configuration"
if ! snort -T -c "$CONF" 2>&1 | tee /tmp/snort-test.log | tail -n 5 | grep -q "successfully validated"; then
    warn "Validation FAILED. Last lines:"
    tail -n 25 /tmp/snort-test.log
    exit 1
fi
log "Snort configuration validated"

# ---------- 9. systemd service ----------
cat > /etc/systemd/system/snort.service <<EOF
[Unit]
Description=Snort 2.9 IDS/IPS
After=network.target

[Service]
Type=simple
User=root
Group=root
ExecStart=/usr/sbin/snort -A fast -q -c $CONF -i $IFACE
ExecStop=/bin/kill -SIGINT \$MAINPID
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now snort
sleep 2
systemctl --no-pager status snort || true

log "Done. Test it:"
echo "  ping -c 4 8.8.8.8"
echo "  sudo tail -f /var/log/snort/alert"
