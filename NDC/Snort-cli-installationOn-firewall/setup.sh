#!/usr/bin/env bash
# Snort 2.9.20 setup for CentOS Stream 9
# Usage: sudo ./snort_setup.sh
# Optional overrides: IFACE=ens160 HOME_NET=192.168.1.0/24 DISABLE_SELINUX=yes sudo -E ./snort_setup.sh

set -euo pipefail

[[ $EUID -eq 0 ]] || { echo "Run as root: sudo $0"; exit 1; }

SNORT_RPM="snort-2.9.20-1.f35.x86_64.rpm"
SNORT_URL="https://www.snort.org/downloads/snort/${SNORT_RPM}"
CONF="/etc/snort/snort.conf"

IFACE="${IFACE:-$(ip route show default | awk '/default/ {print $5; exit}')}"
DISABLE_SELINUX="${DISABLE_SELINUX:-yes}"

[[ -n "$IFACE" ]] || { echo "Could not detect interface. Set IFACE="; exit 1; }

if [[ -z "${HOME_NET:-}" ]]; then
  CIDR=$(ip -4 -o addr show dev "$IFACE" | awk '{print $4; exit}')
  HOME_NET=$(python3 -c "import ipaddress,sys;print(ipaddress.ip_interface(sys.argv[1]).network)" "$CIDR")
fi

echo "[*] Interface: $IFACE | HOME_NET: $HOME_NET"

# --- Packages ---
dnf update -y
dnf install -y epel-release
dnf config-manager --set-enabled crb
dnf update -y
dnf install -y gcc gcc-c++ libnetfilter_queue-devel git flex bison zlib zlib-devel \
  pcre pcre-devel libdnet libdnet-devel libnghttp2 wget xz-devel

# --- Snort RPM ---
cd /root
[[ -f "$SNORT_RPM" ]] || wget "$SNORT_URL"
dnf localinstall -y "./$SNORT_RPM"

# libdnet symlink
DNET=$(ls /usr/lib64/libdnet.so.1* 2>/dev/null | head -n1 || true)
[[ -n "$DNET" ]] && ln -sf "$DNET" /usr/lib64/libdnet.1

snort -V

# --- snort.conf ---
cp -n "$CONF" "${CONF}.bak"

sed -i -E "s|^ipvar HOME_NET .*|ipvar HOME_NET ${HOME_NET}|" "$CONF"
sed -i -E 's|^ipvar EXTERNAL_NET .*|ipvar EXTERNAL_NET !$HOME_NET|' "$CONF"
sed -i -E 's|^var RULE_PATH .*|var RULE_PATH /etc/snort/rules|' "$CONF"
sed -i -E 's|^var SO_RULE_PATH .*|var SO_RULE_PATH /etc/snort/so_rules|' "$CONF"
sed -i -E 's|^var PREPROC_RULE_PATH .*|var PREPROC_RULE_PATH /etc/snort/preproc_rules|' "$CONF"
sed -i -E 's|^var WHITE_LIST_PATH .*|var WHITE_LIST_PATH /etc/snort/rules|' "$CONF"
sed -i -E 's|^var BLACK_LIST_PATH .*|var BLACK_LIST_PATH /etc/snort/rules|' "$CONF"

grep -q '^output unified2: filename snort.log, limit 128' "$CONF" || \
  echo 'output unified2: filename snort.log, limit 128' >> "$CONF"
grep -q '^include \$RULE_PATH/local.rules' "$CONF" || \
  echo 'include $RULE_PATH/local.rules' >> "$CONF"

# --- Rule files & dirs ---
touch /etc/snort/rules/{white_list.rules,black_list.rules,local.rules}
mkdir -p /usr/local/lib/snort_dynamicrules
chown -R snort:snort /usr/local/lib/snort_dynamicrules 2>/dev/null || true

# Test rule
grep -q 'sid:1000001' /etc/snort/rules/local.rules || \
  echo 'alert icmp $HOME_NET any -> $EXTERNAL_NET any (msg:"Ping from LAN"; sid:1000001; rev:001;)' \
  >> /etc/snort/rules/local.rules

# --- Validate config ---
snort -T -c "$CONF" 2>&1 | tee /tmp/snort_test.log | tail -n 5
grep -q "successfully validated" /tmp/snort_test.log || { echo "[!] Config validation failed. See /tmp/snort_test.log"; exit 1; }

# --- systemd service ---
cat > /etc/systemd/system/snort.service <<EOF
[Unit]
Description=Snort NIDS Daemon
After=syslog.target network.target

[Service]
Type=simple
ExecStart=/usr/local/bin/snort -q -u snort -g snort -c ${CONF} -i ${IFACE}
ExecReload=/bin/kill -HUP \$MAINPID
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now snort
systemctl status snort --no-pager -l || true
