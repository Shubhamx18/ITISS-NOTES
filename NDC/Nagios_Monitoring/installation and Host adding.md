# Nagios Core 4.5.14 – Master Installation & Host Monitoring Guide (v2)

One ordered, copy‑paste guide covering **everything from your notes**: Nagios Core + plugins, NCPA (Linux & Windows hosts), NRPE custom bash check, and email alerts.

> **Target OS:** RHEL‑family 8 / 9 (Rocky, AlmaLinux, CentOS Stream). Run as **root**. `dnf` = `yum` (same commands as in your notes).
> **Run each section once, in order.** Do not skip sections. Every section ends with a check – if the check fails, fix it before moving on.

---

## 0. Variables & helper (Nagios server `client2`)

| Role | Hostname | IP |
|------|----------|----|
| Nagios server | `client2` | auto‑detected below |
| Linux client | `client1` | `192.168.74.83` |

```bash
export NAGIOS_VER="4.5.14"
export NAGIOS_SERVER_IP="$(hostname -I | awk '{print $1}')"
export CLIENT1_IP="192.168.74.83"
export NCPA_TOKEN="ditissdemo25"     # must equal community_string on client1's NCPA agent

# Helper: send a command to Nagios (Nagios must be running; times out instead of hanging)
nagcmd() { printf '[%s] %s\n' "$(date +%s)" "$1" | timeout 5 tee -a /usr/local/nagios/var/rw/nagios.cmd >/dev/null || echo "FAILED: is nagios running?"; }

echo "$NAGIOS_SERVER_IP  $CLIENT1_IP  $NCPA_TOKEN"     # all three must print
```

> Variables only live in the current shell. If you open a new terminal, re‑run this block.

| Item | Path |
|------|------|
| Base | `/usr/local/nagios` |
| Main config | `/usr/local/nagios/etc/nagios.cfg` |
| Commands | `/usr/local/nagios/etc/objects/commands.cfg` |
| Contacts | `/usr/local/nagios/etc/objects/contacts.cfg` |
| Hosts / services | `/usr/local/nagios/etc/servers/` |
| Plugins | `/usr/local/nagios/libexec/` |
| Command pipe | `/usr/local/nagios/var/rw/nagios.cmd` |

---

# PART A – NAGIOS SERVER (client2)

## 1. Prerequisites

```bash
# SELinux off (immediately + after reboot)
sed -i 's/^SELINUX=.*/SELINUX=disabled/' /etc/selinux/config
setenforce 0 || true

# Repos (EPEL + CodeReady/CRB/PowerTools for gd-devel)
OS_MAJOR=$(. /etc/os-release; echo "${VERSION_ID%%.*}")
dnf install -y epel-release 'dnf-command(config-manager)'
if [ "$OS_MAJOR" = "8" ]; then
  dnf config-manager --set-enabled powertools
else
  dnf config-manager --set-enabled crb
fi

# Packages (your notes' list, merged)
dnf install -y gcc glibc glibc-common make gettext automake autoconf wget unzip \
  openssl-devel net-snmp net-snmp-utils perl perl-Net-SNMP \
  httpd httpd-tools php php-cli gd gd-devel
```

> Genuine **RHEL** (not Rocky/Alma): `epel-release` is not in its repos – install it from the Fedora EPEL URL and enable CodeReady with `subscription-manager repos --enable codeready-builder-for-rhel-${OS_MAJOR}-$(arch)-rpms`.

**Check:** `rpm -q gd-devel httpd php` prints three package names.

## 2. Build & install Nagios Core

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

> `make install-groups-users` creates user/group `nagios` – run it **only once** (it errors if they already exist).

**Check:** `ls /usr/local/nagios/bin/nagios /etc/httpd/conf.d/nagios.conf`

## 3. Enable the `servers` directory

```bash
mkdir -p /usr/local/nagios/etc/servers
sed -i 's|^#cfg_dir=/usr/local/nagios/etc/servers|cfg_dir=/usr/local/nagios/etc/servers|' /usr/local/nagios/etc/nagios.cfg
grep -n '^cfg_dir=/usr/local/nagios/etc/servers' /usr/local/nagios/etc/nagios.cfg
```

**Check:** exactly one line is printed.

## 4. Web login, firewall, Apache

```bash
# Prompts for a password. "-c" CREATES the file – use it only this first time.
htpasswd -c /usr/local/nagios/etc/htpasswd.users nagiosadmin

systemctl enable --now firewalld
firewall-cmd --permanent --add-service=http
firewall-cmd --reload

systemctl enable --now httpd
```

**Check:** `systemctl is-active httpd firewalld` → `active active`

## 5. Nagios Plugins 2.2.1

```bash
cd /tmp
wget --no-check-certificate -O nagios-plugins.tar.gz https://github.com/nagios-plugins/nagios-plugins/archive/release-2.2.1.tar.gz
tar zxf nagios-plugins.tar.gz
cd /tmp/nagios-plugins-release-2.2.1
./tools/setup
./configure
make
make install
```

**Check:** `ls /usr/local/nagios/libexec/check_ping /usr/local/nagios/libexec/check_http`

> If `./tools/setup` or `make` fails on your OS, download the newest `nagios-plugins-2.4.x.tar.gz` from the nagios-plugins GitHub *Releases* page instead, extract it, and run only `./configure && make && make install`.

## 6. `check_ncpa.py` and `check_nrpe` (server side)

```bash
# --- check_ncpa.py ---
mkdir -p /nagcore && cd /nagcore
wget -O check_ncpa.tar.gz https://assets.nagios.com/downloads/ncpa/check_ncpa.tar.gz
tar xvf check_ncpa.tar.gz
install -o nagios -g nagios -m 775 "$(find /nagcore -name check_ncpa.py | head -n 1)" /usr/local/nagios/libexec/check_ncpa.py
/usr/local/nagios/libexec/check_ncpa.py -V

# --- check_nrpe ---
dnf install -y nagios-plugins-nrpe
cp /usr/lib64/nagios/plugins/check_nrpe /usr/local/nagios/libexec/
chown nagios:nagios /usr/local/nagios/libexec/check_nrpe
```

> If `-V` says `python: command not found`: `dnf install -y python3 python-unversioned-command`, then rerun.

**Check:** `-V` prints a version; `ls -l /usr/local/nagios/libexec/check_nrpe` exists.

## 7. Add commands (safe to re‑run)

> `check-host-alive` already exists in the default file – never redefine it (duplicate = error).

```bash
CMDS=/usr/local/nagios/etc/objects/commands.cfg
cp -a "$CMDS" "$CMDS.bak.$(date +%s)"

grep -q 'command_name[[:space:]]*check_ncpa$' "$CMDS" || cat >> "$CMDS" << 'CMD_EOF'

define command {
    command_name    check_ncpa
    command_line    $USER1$/check_ncpa.py -H $HOSTADDRESS$ $ARG1$
}
CMD_EOF

grep -q 'command_name[[:space:]]*diskcheck_script$' "$CMDS" || cat >> "$CMDS" << 'CMD_EOF'

define command {
    command_name    diskcheck_script
    command_line    $USER1$/check_nrpe -H $HOSTADDRESS$ -c diskcheck_script
}
CMD_EOF
```

**Check:** `grep -c 'command_name[[:space:]]*\(check_ncpa\|diskcheck_script\)$' $CMDS` → `2`

## 8. Validate and start Nagios

```bash
/usr/local/nagios/bin/nagios -v /usr/local/nagios/etc/nagios.cfg | tail -n 6
systemctl enable --now nagios
systemctl is-active nagios httpd
```

**Expected:** `Total Warnings: 0`, `Total Errors: 0`, then `active active`.
Open `http://<server-ip>/nagios/` → user `nagiosadmin`. `localhost` turns **UP** within ~1 minute (default `check-host-alive`).

---

# PART B – ADD HOSTS

> Rules that prevent config errors: host names must match exactly between host and service; services need `use generic-service` + `service_description` + `contact_groups`; **never** put `address` inside `define service`.

## 9. Linux host `client1` (192.168.74.83) via NCPA

### 9.1 On client1 – install the NCPA agent
1. Download the NCPA RPM for your OS from <https://www.nagios.org/ncpa> and install: `dnf install -y ./ncpa-*.rpm`
2. Edit `/usr/local/ncpa/etc/ncpa.cfg` → in `[api]` set `community_string = ditissdemo25` (same as `NCPA_TOKEN`).
3. Firewall + service:

```bash
systemctl enable --now firewalld
firewall-cmd --permanent --add-port=5693/tcp
firewall-cmd --reload
systemctl enable --now ncpa
systemctl restart ncpa
systemctl is-active ncpa
```

> NCPA 2.x uses services `ncpa_listener` / `ncpa_passive` instead of `ncpa`.

### 9.2 On the server – test first (do not continue until this returns a version)

```bash
/usr/local/nagios/libexec/check_ncpa.py -H "$CLIENT1_IP" -t "$NCPA_TOKEN" -P 5693 -M system/agent_version
```

### 9.3 On the server – define host and services

```bash
: "${CLIENT1_IP:?set CLIENT1_IP (section 0)}" "${NCPA_TOKEN:?set NCPA_TOKEN (section 0)}"

cat > /usr/local/nagios/etc/servers/client1.cfg << HOST_EOF
define host {
    use                     linux-server
    host_name               client1
    alias                   client1
    address                 ${CLIENT1_IP}
    icon_image              linux40.png
    statusmap_image         linux40.gd2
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
```

Only if it shows `Total Errors: 0`:

```bash
systemctl restart nagios
```

## 10. Windows host via NCPA

### 10.1 On the Windows server
1. Download the NCPA Windows agent from <https://www.nagios.org/ncpa>.
2. Install the Visual C++ redistributable first (`vcredist` – x86 for 32‑bit / x64 for 64‑bit) if required.
3. Run the NCPA installer and **note the token**.
4. Allow inbound TCP **5693** in Windows Firewall.

### 10.2 On the Nagios server

```bash
export WIN_IP="192.168.1.10"      # <-- your Windows server IP
export WIN_TOKEN="mytoken"        # <-- token from the NCPA installer

# test first
/usr/local/nagios/libexec/check_ncpa.py -H "$WIN_IP" -t "$WIN_TOKEN" -P 5693 -M system/agent_version
```

```bash
: "${WIN_IP:?}" "${WIN_TOKEN:?}"

cat > /usr/local/nagios/etc/servers/win-server1.cfg << WIN_EOF
define host {
    use                     windows-server
    host_name               win-server1
    alias                   win-server1
    address                 ${WIN_IP}
    check_command           check_ncpa!-t '${WIN_TOKEN}' -P 5693 -M system/agent_version
    icon_image              win40.png
    statusmap_image         win40.gd2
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
```

Only if `Total Errors: 0`: `systemctl restart nagios`

> The host check uses NCPA, not ping, because Windows blocks ICMP by default. Your notes used the images `ncpa.png`; those are not shipped with Nagios, so the built‑in `win40` icons are used. To use your own, copy `ncpa.png` into `/usr/local/nagios/share/images/logos/` and change `icon_image`/`statusmap_image` to it.
> Repeat this block with a new `host_name`/file name for every additional Windows server.

## 11. Custom bash script via NRPE (disk usage on client1)

### 11.1 On client1

```bash
# >>> set the real IP of client2 (run `hostname -I` on client2) <<<
export NAGIOS_SERVER_IP="192.168.74.239"
echo "$NAGIOS_SERVER_IP"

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
/usr/lib64/nagios/plugins/disk_check.sh        # must print OK/WARNING/CRITICAL
```

> Your original script used `case` patterns such as `[1-84]*`; those are character classes, not number ranges, so results were wrong. This version compares numbers (warning ≥ 80 %, critical ≥ 90 %; edit `WARN`/`CRIT` if you prefer other limits).

```bash
cp -a /etc/nagios/nrpe.cfg /etc/nagios/nrpe.cfg.bak
sed -i "s|^allowed_hosts=.*|allowed_hosts=127.0.0.1,::1,${NAGIOS_SERVER_IP}|" /etc/nagios/nrpe.cfg
grep -q '^command\[diskcheck_script\]' /etc/nagios/nrpe.cfg || \
  echo 'command[diskcheck_script]=/usr/lib64/nagios/plugins/disk_check.sh' >> /etc/nagios/nrpe.cfg
grep -nE '^allowed_hosts|^command\[diskcheck_script\]' /etc/nagios/nrpe.cfg

systemctl enable --now firewalld
firewall-cmd --permanent --add-port=5666/tcp
firewall-cmd --reload
systemctl enable --now nrpe
systemctl restart nrpe
systemctl is-active nrpe
```

### 11.2 On the Nagios server
(`diskcheck_script` command was already added in section 7.)

```bash
# test first – must print OK/WARNING/CRITICAL
/usr/local/nagios/libexec/check_nrpe -H "$CLIENT1_IP" -c diskcheck_script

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
```

Only if `Total Errors: 0`: `systemctl restart nagios`

---

# PART C – EMAIL ALERTS (server)

Reference from your notes: <https://bobcares.com/blog/nagios-email-notification-configuration/> – the steps below do the same thing completely.

## 12. Mail system

```bash
dnf install -y postfix mailx cyrus-sasl-plain
systemctl enable --now postfix
command -v mail          # must print a path (Nagios uses /bin/mail)
```

### Option 1 – Local/direct delivery (lab only)
Many networks block outbound port 25, so external delivery may fail. Use Option 2 for real inboxes.

### Option 2 – Gmail relay (recommended)
Needs a Gmail **App Password** (2‑step verification enabled).

```bash
postconf -e 'relayhost = [smtp.gmail.com]:587'
postconf -e 'smtp_use_tls = yes'
postconf -e 'smtp_tls_security_level = encrypt'
postconf -e 'smtp_tls_CAfile = /etc/pki/tls/certs/ca-bundle.crt'
postconf -e 'smtp_sasl_auth_enable = yes'
postconf -e 'smtp_sasl_security_options = noanonymous'
postconf -e 'smtp_sasl_password_maps = hash:/etc/postfix/sasl_passwd'

echo "[smtp.gmail.com]:587 your_gmail@gmail.com:YOUR_APP_PASSWORD" > /etc/postfix/sasl_passwd
chmod 600 /etc/postfix/sasl_passwd
postmap /etc/postfix/sasl_passwd
chmod 600 /etc/postfix/sasl_passwd.db
postfix check
systemctl restart postfix
```

### Test mail (both options)

```bash
echo "Nagios mail test" | mail -s "Nagios test" you@example.com
sleep 5; tail -n 15 /var/log/maillog      # look for status=sent
```

## 13. Point Nagios at your email

```bash
export ALERT_EMAIL="you@example.com"      # no spaces, no & or | characters

sed -i -E "s/^([[:space:]]*email[[:space:]]+)[^[:space:];]+/\1${ALERT_EMAIL}/" /usr/local/nagios/etc/objects/contacts.cfg
sed -i -E "s/^admin_email=.*/admin_email=${ALERT_EMAIL}/" /usr/local/nagios/etc/nagios.cfg

grep -nE '^[[:space:]]*email' /usr/local/nagios/etc/objects/contacts.cfg
/usr/local/nagios/bin/nagios -v /usr/local/nagios/etc/nagios.cfg | tail -n 6
```

Only if `Total Errors: 0`: `systemctl restart nagios`

## 14. Send a test Nagios notification

```bash
nagcmd "SEND_CUSTOM_HOST_NOTIFICATION;client1;1;nagiosadmin;Test alert from Nagios"
sleep 5; tail -n 10 /var/log/maillog
```

An email titled “CUSTOM Host Alert: client1 …” should arrive.

---

# PART D – FINAL VERIFICATION

```bash
# 1. Services
systemctl is-active nagios httpd postfix

# 2. Config
/usr/local/nagios/bin/nagios -v /usr/local/nagios/etc/nagios.cfg | tail -n 6

# 3. Force immediate checks, then wait for status.dat refresh (every ~10 s)
nagcmd "SCHEDULE_FORCED_HOST_CHECK;localhost;$(date +%s)"
nagcmd "SCHEDULE_FORCED_HOST_CHECK;client1;$(date +%s)"
sleep 15

# 4. Host states (current_state=0 means UP)
awk '/^hoststatus[[:space:]]*\{/{inb=1; b=""} inb{b=b $0 "\n"} inb && /^[[:space:]]*\}/{inb=0; if (b ~ /host_name=(localhost|client1)\n/) printf "%s", b}' \
  /usr/local/nagios/var/status.dat | grep -E "host_name=|current_state=|plugin_output="

# 5. Agents
/usr/local/nagios/libexec/check_ncpa.py -H "$CLIENT1_IP" -t "$NCPA_TOKEN" -P 5693 -M system/agent_version
/usr/local/nagios/libexec/check_nrpe -H "$CLIENT1_IP" -c diskcheck_script
```

**Expected:** all `active` · `Total Warnings: 0`, `Total Errors: 0` · `localhost` and `client1` show `current_state=0` · every service OK in the web UI (give it up to 5 minutes for first scheduled checks).

---

# Troubleshooting

| Symptom | Cause / Fix |
|---------|-------------|
| `Service has no check_command / description` | Add the missing line; never put `address` in `define service`. |
| `Duplicate definition` | Command/host/service defined twice – remove one copy (`grep -rn "name" /usr/local/nagios/etc`). |
| `nagcmd` prints `FAILED` | Nagios not running: `systemctl start nagios`. |
| Web UI 403 / 500 | `usermod -a -G nagios apache && systemctl restart httpd`; confirm `getenforce` is not Enforcing. |
| Login loop | `htpasswd /usr/local/nagios/etc/htpasswd.users nagiosadmin` (**no** `-c`). |
| `check_ncpa.py` timeout | Port 5693 blocked or NCPA service not running on the client. |
| `check_ncpa.py` Unauthorized | Token ≠ `community_string` on the client. |
| `check_nrpe` SSL handshake error | Server IP not in `allowed_hosts`; `systemctl restart nrpe`. |
| `check_nrpe` command not defined / 0 bytes | `command[diskcheck_script]` missing in `/etc/nagios/nrpe.cfg`; restart `nrpe`. |
| No email | `tail /var/log/maillog`; check relay password and `email` in `contacts.cfg`. |
| Host DOWN but machine is up | ICMP blocked – use `check_command check_ncpa!…system/agent_version` as the host check. |
| `dnf` “No match for argument” | EPEL/CRB repo not enabled – redo section 1. |

---

# Appendix – Notes → Guide map

| Your notes | Section |
|-----------|---------|
| SELinux, packages, build, install steps 1‑22 | 1 – 4, 8 |
| Plugin install (2.2.1) | 5 |
| `nagios-plugins-nrpe`, copy `check_nrpe` | 6 |
| NRPE bash disk script (client + server) | 7, 11 |
| Windows NCPA (vcredist, token, check_ncpa.py, host + 3 services) | 6, 7, 10 |
| Email notification | 12 – 14 |
| Verify config / restart | every section + Part D |

```bash
# Daily commands
/usr/local/nagios/bin/nagios -v /usr/local/nagios/etc/nagios.cfg   # always validate first
systemctl restart nagios
tail -f /usr/local/nagios/var/nagios.log
```
