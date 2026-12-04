# Nagios Core 4.5.14 – Master Installation & Host Monitoring Guide

Complete, ordered, copy‑paste guide: install Nagios Core + plugins on the monitoring server, then add Linux hosts (NCPA), Windows hosts (NCPA), custom bash checks (NRPE) and email alerts.

> **Target OS:** RHEL‑family 8/9 (Rocky / AlmaLinux / RHEL / CentOS Stream). Run everything as **root** (or prefix with `sudo`).

---

## 0. Environment & Variables

| Role | Hostname | IP |
|------|----------|----|
| Nagios server | `client2` | `<NAGIOS_SERVER_IP>` (find with `hostname -I`) |
| Linux client | `client1` | `192.168.74.83` |

Set these once in your shell on the **server** and reuse them below:

```bash
export NAGIOS_VER="4.5.14"
export NAGIOS_SERVER_IP="$(hostname -I | awk '{print $1}')"
export CLIENT1_IP="192.168.74.83"
export NCPA_TOKEN="ditissdemo25"        # must match the token set on the client's NCPA agent
```

Paths used throughout:

| Item | Path |
|------|------|
| Nagios base | `/usr/local/nagios` |
| Main config | `/usr/local/nagios/etc/nagios.cfg` |
| Commands | `/usr/local/nagios/etc/objects/commands.cfg` |
| Contacts | `/usr/local/nagios/etc/objects/contacts.cfg` |
| Host/service files | `/usr/local/nagios/etc/servers/` |
| Plugins | `/usr/local/nagios/libexec/` |
| Command pipe | `/usr/local/nagios/var/rw/nagios.cmd` |

---

# PART A – NAGIOS SERVER (client2)

## 1. Prerequisites

```bash
# Disable SELinux (immediate + persistent after reboot)
sed -i 's/^SELINUX=.*/SELINUX=disabled/' /etc/selinux/config
setenforce 0

# Repos needed for gd-devel and EPEL packages
dnf install -y epel-release 'dnf-command(config-manager)'
# EL9 / Alma 9 / Rocky 9:
dnf config-manager --set-enabled crb 2>/dev/null || dnf config-manager --set-enabled powertools

# Build + runtime packages
dnf install -y gcc glibc glibc-common make gettext automake autoconf wget unzip \
  openssl-devel net-snmp net-snmp-utils perl perl-Net-SNMP \
  httpd php php-cli gd gd-devel
```

> EL8 uses the `powertools` repo, EL9 uses `crb`. The command above tries `crb` first, then `powertools`.

## 2. Build & Install Nagios Core

```bash
cd /tmp
wget -O nagioscore.tar.gz "https://assets.nagios.com/downloads/nagioscore/releases/nagios-${NAGIOS_VER}.tar.gz"
tar xzf nagioscore.tar.gz
cd /tmp/nagios-${NAGIOS_VER}

./configure --with-httpd-conf=/etc/httpd/conf.d
make all
make install-groups-users
usermod -a -G nagios apache
make install
make install-daemoninit
make install-commandmode
make install-config
make install-webconf
```

## 3. Enable the `servers` config directory

All hosts will be kept as separate files here:

```bash
mkdir -p /usr/local/nagios/etc/servers
sed -i 's|^#cfg_dir=/usr/local/nagios/etc/servers|cfg_dir=/usr/local/nagios/etc/servers|' /usr/local/nagios/etc/nagios.cfg
grep -n '^cfg_dir=/usr/local/nagios/etc/servers' /usr/local/nagios/etc/nagios.cfg   # must print one line
```

## 4. Web login, firewall, Apache

```bash
# Create web admin (prompts for password; -c creates the file – use it ONLY the first time)
htpasswd -c /usr/local/nagios/etc/htpasswd.users nagiosadmin

# Firewall
systemctl enable --now firewalld
firewall-cmd --permanent --add-service=http
firewall-cmd --reload

# Apache
systemctl enable --now httpd
```

## 5. Install Nagios Plugins (2.2.1)

```bash
cd /tmp
wget --no-check-certificate -O nagios-plugins.tar.gz https://github.com/nagios-plugins/nagios-plugins/archive/release-2.2.1.tar.gz
tar zxf nagios-plugins.tar.gz
cd /tmp/nagios-plugins-release-2.2.1
./tools/setup
./configure
make
make install

ls /usr/local/nagios/libexec/check_ping     # must exist
```

## 6. Install NCPA & NRPE check tools (server side)

```bash
# --- check_ncpa.py (Linux + Windows hosts via NCPA) ---
mkdir -p /tmp/ncpa && cd /tmp/ncpa
wget -O check_ncpa.tar.gz https://assets.nagios.com/downloads/ncpa/check_ncpa.tar.gz
tar xvf check_ncpa.tar.gz
install -o nagios -g nagios -m 775 "$(find /tmp/ncpa -name check_ncpa.py | head -n 1)" /usr/local/nagios/libexec/check_ncpa.py
/usr/local/nagios/libexec/check_ncpa.py -V

# --- check_nrpe (custom scripts via NRPE) ---
dnf install -y nagios-plugins-nrpe
cp /usr/lib64/nagios/plugins/check_nrpe /usr/local/nagios/libexec/
chown nagios:nagios /usr/local/nagios/libexec/check_nrpe
```

> If `check_ncpa.py -V` says `python: command not found`, run: `dnf install -y python3 python-unversioned-command`.

## 7. Add commands to `commands.cfg`

> `check-host-alive` already exists in the default file – **do not redefine it** (duplicates cause errors). Only add the two new commands:

```bash
cat >> /usr/local/nagios/etc/objects/commands.cfg << 'CMD_EOF'

define command {
    command_name    check_ncpa
    command_line    $USER1$/check_ncpa.py -H $HOSTADDRESS$ $ARG1$
}

define command {
    command_name    check_nrpe
    command_line    $USER1$/check_nrpe -H $HOSTADDRESS$ -c $ARG1$
}
CMD_EOF
```

## 8. Validate and start Nagios

```bash
/usr/local/nagios/bin/nagios -v /usr/local/nagios/etc/nagios.cfg | tail -n 6   # Errors: 0
systemctl enable --now nagios
systemctl is-active nagios httpd                                              # active active
```

Open: `http://<NAGIOS_SERVER_IP>/nagios/` → login `nagiosadmin`.
`localhost` should turn **UP** within a minute (it uses `check-host-alive`).

---

# PART B – ADD HOSTS

> Host names below must be **identical** in host and service definitions. Every service needs `use generic-service`, `service_description`, and a contact (`contact_groups admins` includes `nagiosadmin`).

## 9. Add Linux host `client1` (192.168.74.83) via NCPA

### 9.1 On client1 – install the NCPA agent

1. Download the NCPA RPM for your OS from <https://www.nagios.org/ncpa> and install it: `dnf install -y ./ncpa-*.rpm`
2. Set the token in `/usr/local/ncpa/etc/ncpa.cfg` → `community_string = ditissdemo25` (same as `NCPA_TOKEN`).
3. Open the port and restart:

```bash
firewall-cmd --permanent --add-port=5693/tcp
firewall-cmd --reload
systemctl enable --now ncpa
systemctl restart ncpa
```

### 9.2 On the server – test connectivity first

```bash
/usr/local/nagios/libexec/check_ncpa.py -H ${CLIENT1_IP} -t "${NCPA_TOKEN}" -P 5693 -M system/agent_version
```

Must return the agent version (not a timeout/auth error).

### 9.3 On the server – define host + services

```bash
cat > /usr/local/nagios/etc/servers/client1.cfg << HOST_EOF
define host {
    use                     linux-server
    host_name               client1
    alias                   client1
    address                 ${CLIENT1_IP}
    max_check_attempts      5
    check_interval          5
    retry_interval          1
    check_period            24x7
    contact_groups          admins
    notification_interval   60
    notification_period     24x7
    register                1
}

define service {
    use                     generic-service
    host_name               client1
    service_description     CPU Usage
    check_command           check_ncpa!-t '${NCPA_TOKEN}' -P 5693 -M cpu/percent -w 20 -c 40 -q 'aggregate=avg'
    contact_groups          admins
}

define service {
    use                     generic-service
    host_name               client1
    service_description     Memory Usage
    check_command           check_ncpa!-t '${NCPA_TOKEN}' -P 5693 -M memory/virtual -w 50 -c 80 -u G
    contact_groups          admins
}

define service {
    use                     generic-service
    host_name               client1
    service_description     Process Count
    check_command           check_ncpa!-t '${NCPA_TOKEN}' -P 5693 -M processes -w 150 -c 200
    contact_groups          admins
}
HOST_EOF

chown nagios:nagios /usr/local/nagios/etc/servers/client1.cfg
chmod 664 /usr/local/nagios/etc/servers/client1.cfg

/usr/local/nagios/bin/nagios -v /usr/local/nagios/etc/nagios.cfg | tail -n 6
systemctl restart nagios
```

## 10. Add a Windows host via NCPA

### 10.1 On the Windows server
1. Download the NCPA Windows installer from <https://www.nagios.org/ncpa> and install it (install the Visual C++ redistributable first if the installer asks).
2. Note the **token** you set during install.
3. Make sure inbound TCP **5693** is allowed in Windows Firewall.

### 10.2 On the Nagios server
Replace `WIN_IP` and `WIN_TOKEN`:

```bash
export WIN_IP="192.168.1.10"
export WIN_TOKEN="mytoken"

cat > /usr/local/nagios/etc/servers/win-server1.cfg << WIN_EOF
define host {
    use                     windows-server
    host_name               win-server1
    alias                   win-server1
    address                 ${WIN_IP}
    check_command           check_ncpa!-t '${WIN_TOKEN}' -P 5693 -M system/agent_version
    max_check_attempts      5
    check_interval          5
    retry_interval          1
    check_period            24x7
    contact_groups          admins
    notification_interval   60
    notification_period     24x7
    notifications_enabled   1
    register                1
}

define service {
    use                     generic-service
    host_name               win-server1
    service_description     CPU Usage
    check_command           check_ncpa!-t '${WIN_TOKEN}' -P 5693 -M cpu/percent -w 20 -c 40 -q 'aggregate=avg'
    contact_groups          admins
}

define service {
    use                     generic-service
    host_name               win-server1
    service_description     Memory Usage
    check_command           check_ncpa!-t '${WIN_TOKEN}' -P 5693 -M memory/virtual -w 50 -c 80 -u G
    contact_groups          admins
}

define service {
    use                     generic-service
    host_name               win-server1
    service_description     Process Count
    check_command           check_ncpa!-t '${WIN_TOKEN}' -P 5693 -M processes -w 150 -c 200
    contact_groups          admins
}
WIN_EOF

chown nagios:nagios /usr/local/nagios/etc/servers/win-server1.cfg
/usr/local/nagios/bin/nagios -v /usr/local/nagios/etc/nagios.cfg | tail -n 6
systemctl restart nagios
```

> The host check uses NCPA (not ping) because Windows blocks ICMP by default.

## 11. Custom bash script check via NRPE (disk usage on client1)

### 11.1 On client1

```bash
dnf install -y epel-release
dnf install -y nrpe nagios-plugins-disk
mkdir -p /usr/lib64/nagios/plugins

cat > /usr/lib64/nagios/plugins/disk_check.sh << 'DISK_EOF'
#!/bin/bash
WARN=80
CRIT=90
used_space=$(df -P / | awk 'NR==2 {gsub("%","",$5); print $5}')

if ! [[ "$used_space" =~ ^[0-9]+$ ]]; then
  echo "UNKNOWN - could not read disk usage"
  exit 3
elif [ "$used_space" -ge "$CRIT" ]; then
  echo "CRITICAL - ${used_space}% of disk space used."
  exit 2
elif [ "$used_space" -ge "$WARN" ]; then
  echo "WARNING - ${used_space}% of disk space used."
  exit 1
else
  echo "OK - ${used_space}% of disk space used."
  exit 0
fi
DISK_EOF
chmod +x /usr/lib64/nagios/plugins/disk_check.sh
/usr/lib64/nagios/plugins/disk_check.sh     # test locally
```

> The original script used `case` patterns like `[1-84]*`, which are character classes (not number ranges) and give wrong results. This version uses proper numeric comparisons.

Allow the Nagios server and register the command (replace the IP with your server's):

```bash
sed -i 's/^allowed_hosts=.*/allowed_hosts=127.0.0.1,::1,<NAGIOS_SERVER_IP>/' /etc/nagios/nrpe.cfg
echo 'command[diskcheck_script]=/usr/lib64/nagios/plugins/disk_check.sh' >> /etc/nagios/nrpe.cfg

firewall-cmd --permanent --add-port=5666/tcp
firewall-cmd --reload
systemctl enable --now nrpe
systemctl restart nrpe
```

### 11.2 On the Nagios server

```bash
# Test first
/usr/local/nagios/libexec/check_nrpe -H ${CLIENT1_IP} -c diskcheck_script

# Command
cat >> /usr/local/nagios/etc/objects/commands.cfg << 'NRPE_CMD_EOF'

define command {
    command_name    diskcheck_script
    command_line    $USER1$/check_nrpe -H $HOSTADDRESS$ -c diskcheck_script
}
NRPE_CMD_EOF

# Service (host_name must match the host defined in section 9)
cat > /usr/local/nagios/etc/servers/client1-nrpe.cfg << 'SVC_EOF'
define service {
    use                     generic-service
    host_name               client1
    service_description     Custom Disk Checker Bash Script
    check_command           diskcheck_script
    contact_groups          admins
}
SVC_EOF
chown nagios:nagios /usr/local/nagios/etc/servers/client1-nrpe.cfg

/usr/local/nagios/bin/nagios -v /usr/local/nagios/etc/nagios.cfg | tail -n 6
systemctl restart nagios
```

---

# PART C – EMAIL ALERTS (server)

## 12. Mail system

```bash
dnf install -y postfix s-nail cyrus-sasl-plain
systemctl enable --now postfix
```

### Option 1 – Direct/local delivery (lab)
No further config needed; test with:

```bash
echo "Nagios mail test" | mail -s "Nagios test" you@example.com
```

### Option 2 – Relay via Gmail (internet delivery)
Use a Gmail **App Password** (requires 2‑step verification).

```bash
cat >> /etc/postfix/main.cf << 'PF_EOF'
relayhost = [smtp.gmail.com]:587
smtp_use_tls = yes
smtp_tls_security_level = encrypt
smtp_tls_CAfile = /etc/pki/tls/certs/ca-bundle.crt
smtp_sasl_auth_enable = yes
smtp_sasl_security_options = noanonymous
smtp_sasl_password_maps = hash:/etc/postfix/sasl_passwd
PF_EOF

echo "[smtp.gmail.com]:587 your_gmail@gmail.com:YOUR_APP_PASSWORD" > /etc/postfix/sasl_passwd
chmod 600 /etc/postfix/sasl_passwd
postmap /etc/postfix/sasl_passwd
systemctl restart postfix

echo "Nagios mail test" | mail -s "Nagios test" you@example.com
tail -n 20 /var/log/maillog      # check for "status=sent"
```

## 13. Point Nagios at your email

```bash
export ALERT_EMAIL="you@example.com"

# Contact email
sed -i -E "s/^([[:space:]]*email[[:space:]]+)[^[:space:];]+/\1${ALERT_EMAIL}/" /usr/local/nagios/etc/objects/contacts.cfg
# Admin email in main config
sed -i -E "s/^admin_email=.*/admin_email=${ALERT_EMAIL}/" /usr/local/nagios/etc/nagios.cfg

grep -n "email" /usr/local/nagios/etc/objects/contacts.cfg | head
/usr/local/nagios/bin/nagios -v /usr/local/nagios/etc/nagios.cfg | tail -n 6
systemctl restart nagios
```

The default `notify-host-by-email` / `notify-service-by-email` commands already use `/bin/mail`, which `s-nail` provides.

## 14. Send a test Nagios notification

```bash
NOW=$(date +%s)
printf "[%s] SEND_CUSTOM_HOST_NOTIFICATION;client1;1;nagiosadmin;Test alert from Nagios\n" "$NOW" > /usr/local/nagios/var/rw/nagios.cmd
```

Check your inbox (and `/var/log/maillog`).

---

# PART D – VERIFY EVERYTHING

```bash
# 1. Services running
systemctl is-active nagios httpd postfix

# 2. Config clean
/usr/local/nagios/bin/nagios -v /usr/local/nagios/etc/nagios.cfg | tail -n 6   # Warnings: 0, Errors: 0

# 3. Force immediate checks
NOW=$(date +%s)
printf "[%s] SCHEDULE_FORCED_HOST_CHECK;localhost;%s\n" "$NOW" "$NOW" > /usr/local/nagios/var/rw/nagios.cmd
printf "[%s] SCHEDULE_FORCED_HOST_CHECK;client1;%s\n" "$NOW" "$NOW" > /usr/local/nagios/var/rw/nagios.cmd
sleep 5

# 4. Host states (current_state=0 means UP)
awk '/hoststatus \{/{blk=""} {blk=blk $0 "\n"} /host_name=(localhost|client1)$/{print blk}' /usr/local/nagios/var/status.dat \
  | grep -E "host_name=|current_state=|plugin_output="

# 5. Agent connectivity
/usr/local/nagios/libexec/check_ncpa.py -H ${CLIENT1_IP} -t "${NCPA_TOKEN}" -P 5693 -M system/agent_version
/usr/local/nagios/libexec/check_nrpe -H ${CLIENT1_IP} -c diskcheck_script
```

**Expected:** `active` for all services · `Total Errors: 0` · `localhost` and `client1` both `current_state=0` · all services OK in the web UI.

---

# Troubleshooting

| Symptom | Cause / Fix |
|---------|-------------|
| `Error: Service has no check_command / description` | Each service needs `service_description` and `check_command`; never put `address` inside a `define service`. |
| `Duplicate definition` for `check-host-alive` | It already exists in default `commands.cfg`; remove your extra copy. |
| `Could not open command file ... nagios.cmd` | Nagios not running yet: `systemctl start nagios`. |
| Web UI 403 / "Internal Server Error" | `usermod -a -G nagios apache`, `systemctl restart httpd`, ensure SELinux is disabled. |
| Web UI asks login repeatedly | Re-create user: `htpasswd /usr/local/nagios/etc/htpasswd.users nagiosadmin` (no `-c`). |
| `check_ncpa.py` timeout | Port 5693 blocked on client firewall, or NCPA service not running. |
| `check_ncpa.py` "Unauthorized" | Token mismatch with `community_string` on the client. |
| `check_nrpe: Could not complete SSL handshake` | Server IP missing in `allowed_hosts` of `/etc/nagios/nrpe.cfg`; restart `nrpe`. |
| `CHECK_NRPE: Received 0 bytes` / command not defined | `command[diskcheck_script]` missing in `nrpe.cfg`; restart `nrpe`. |
| No emails received | `tail /var/log/maillog`; verify relay credentials and that the contact email is set. |
| Host DOWN though server is up | ICMP blocked: for those hosts use `check_command check_ncpa!...agent_version` instead of ping. |

---

## Quick Command Reference

```bash
systemctl restart nagios                                   # after any config change
/usr/local/nagios/bin/nagios -v /usr/local/nagios/etc/nagios.cfg   # always validate first
tail -f /usr/local/nagios/var/nagios.log                   # live Nagios log
```
