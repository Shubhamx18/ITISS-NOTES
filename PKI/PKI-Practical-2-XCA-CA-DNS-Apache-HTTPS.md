# Site Security with XCA (GUI) & Interactive Apache Setup — Ubuntu

Example Domain: `www.cdac.ac.in` *(replace with your exam domain)*

```
rootca ──signs──► subca ──signs──► serverca (SAN: www.cdac.ac.in, cdac.ac.in)
```

---

## Step 1: Install Packages, Enable Apache Modules & Open Firewall

```bash
# 1. Update APT and install OpenSSL, XCA, and Apache2
sudo apt update
sudo apt install -y openssl xca apache2

# 2. Enable required Apache modules
sudo a2enmod ssl headers rewrite

# 3. Allow HTTP & HTTPS through UFW (if enabled)
sudo ufw allow 'Apache Full'
sudo ufw reload

# 4. Create working directories
mkdir -p ~/pkilab ~/testxca
```

*(Verification: Run `apache2 -v` and `xca --version` to confirm installation.)*

---

## Step 2: Create XCA Database

1. Open terminal and run `xca`.
2. Click **File → New Database**.
3. Save inside `~/testxca` as `ditiss`.
4. Leave password **empty** → click **OK**.

*(Verification: Confirm `~/testxca/ditiss.xdb` exists.)*

---

## Step 3: Create Root CA (`rootca`)

1. **Create Key:**
   * **Private Keys** tab → **New Key**
   * **Name:** `rootca` | **Type:** `RSA` | **Size:** `4096` → **Create**
2. **Create Certificate:**
   * **Certificates** tab → **New Certificate**
   * **Source:** Self-signed | **Algorithm:** `SHA 256` | **Template:** `[default] CA` → click **Apply extensions**
   * **Subject:** **Internal Name:** `rootca` | **Country:** `IN` | **Org:** `CDAC` | **Common Name:** `rootca` | **Key:** `rootca`
   * **Extensions:** **Type:** `Certification Authority` | **Time:** `10 years` → click **Apply**
   * **Key usage:** Check `Certificate Sign` & `CRL Sign` → click **OK**

*(Verification: `rootca` appears in the **Certificates** tab.)*

---

## Step 4: Create Sub CA (`subca`)

1. **Create Key:**
   * **Private Keys** tab → **New Key**
   * **Name:** `subca` | **Type:** `RSA` | **Size:** `2048` → **Create**
2. **Create Certificate:**
   * **Certificates** tab → **New Certificate**
   * **Source:** Sign with `rootca` | **Template:** `[default] CA` → click **Apply extensions**
   * **Subject:** **Internal Name:** `subca` | **Common Name:** `subca` | **Key:** `subca`
   * **Extensions:** **Type:** `Certification Authority` | **Path length:** `0` | **Time:** `5 years` → click **Apply**
   * **Key usage:** Check `Certificate Sign` & `CRL Sign` → click **OK**

*(Verification: `subca` appears nested under `rootca`.)*

---

## Step 5: Create Server Certificate (`serverca`) with SAN

1. **Create Key:**
   * **Private Keys** tab → **New Key**
   * **Name:** `serverca` | **Type:** `RSA` | **Size:** `2048` → **Create**
2. **Create Certificate:**
   * **Certificates** tab → **New Certificate**
   * **Source:** Sign with `subca` | **Template:** `[default] TLS_server` → click **Apply extensions** *(do this first)*
   * **Subject:** **Internal Name:** `serverca` | **Common Name:** `www.cdac.ac.in` | **Key:** `serverca`
   * **Extensions:** **Type:** `End Entity` | **Time:** `1 year` → click **Apply**
   * **Subject Alternative Name (SAN):** `DNS:www.cdac.ac.in, DNS:cdac.ac.in` *(must match the domain you enter in the Apache script)*
   * **Key usage:** Check `Digital Signature`, `Key Encipherment`, `TLS Web Server Authentication` → click **OK**

*(Verification: `serverca` appears nested under `subca`.)*

---

## Step 6: Export Certificates and Private Key to `~/pkilab`

Export the following four files from XCA into `~/pkilab`:

| Tab | Item | Format | Save As |
| :--- | :--- | :--- | :--- |
| **Certificates** | `rootca` | PEM | `~/pkilab/rootca.crt` |
| **Certificates** | `subca` | PEM | `~/pkilab/subca.crt` |
| **Certificates** | `serverca` | PEM | `~/pkilab/serverca.crt` |
| **Private Keys** | `serverca` | PEM private *(no password)* | `~/pkilab/serverca.key` |

*(Verification: Run `ls -lh ~/pkilab` and confirm `head -n 1 ~/pkilab/serverca.key` starts with `-----BEGIN RSA PRIVATE KEY-----` or `-----BEGIN PRIVATE KEY-----`.)*

---

## Step 7: Generate `fullchain.crt`, Verify Chain & Move to `/etc/ssl/ditiss`

```bash
cd ~/pkilab

# 1. Combine server certificate + subca intermediate certificate into fullchain.crt
cat serverca.crt subca.crt > fullchain.crt

# 2. Verify trust chain (Expected: serverca.crt: OK)
openssl verify -CAfile rootca.crt -untrusted subca.crt serverca.crt

# 3. Check SAN domains & CA:FALSE on server certificate
openssl x509 -in fullchain.crt -noout -ext subjectAltName,basicConstraints

# 4. Check CA:TRUE on root certificate
openssl x509 -in rootca.crt -noout -ext basicConstraints

# 5. Confirm fullchain.crt and serverca.key modulus match
openssl x509 -noout -modulus -in fullchain.crt | openssl md5
openssl rsa -noout -modulus -in serverca.key | openssl md5

# 6. Copy fullchain.crt and serverca.key to /etc/ssl/ditiss and secure permissions
sudo mkdir -p /etc/ssl/ditiss
sudo cp ~/pkilab/fullchain.crt ~/pkilab/serverca.key /etc/ssl/ditiss/
sudo chown root:root /etc/ssl/ditiss/*
sudo chmod 644 /etc/ssl/ditiss/fullchain.crt
sudo chmod 600 /etc/ssl/ditiss/serverca.key
```

*(Verification: `openssl verify` returns `serverca.crt: OK`, both MD5 hashes match, and `ls -lh /etc/ssl/ditiss` shows `fullchain.crt` and `serverca.key`.)*

---

## Step 8: Run Interactive Apache Hosting Script

Create and execute `~/pkilab/host_apache.sh` to interactively configure your domain name, website content, `/etc/hosts`, and Apache HTTPS VirtualHost:

```bash
cat > ~/pkilab/host_apache.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
  echo "Please run with sudo or as root: sudo bash $0"
  exit 1
fi

echo "=== Ubuntu Apache HTTPS VirtualHost Setup ==="

# 1. Ask what domain to host
read -rp "Primary domain to host (e.g., www.cdac.ac.in): " DOMAIN
DOMAIN="${DOMAIN// /}"
if [[ -z "$DOMAIN" ]]; then
  echo "Error: Primary domain cannot be empty."
  exit 1
fi

read -rp "Additional domain aliases (space-separated, optional, e.g., cdac.ac.in): " ALIASES

# 2. Ask what content to add
echo ""
echo "Choose website content option:"
echo "  1) Enter single-line text or HTML"
echo "  2) Enter multi-line HTML (finish with Ctrl+D)"
echo "  3) Use default page (<h1>Welcome to <domain></h1>)"
read -rp "Select [1/2/3] (default 3): " CONTENT_CHOICE
CONTENT_CHOICE="${CONTENT_CHOICE:-3}"

HTML_CONTENT=""
case "$CONTENT_CHOICE" in
  1)
    read -rp "Enter page content (HTML or text): " HTML_CONTENT
    [[ -z "$HTML_CONTENT" ]] && HTML_CONTENT="<h1>Welcome to ${DOMAIN}</h1>"
    ;;
  2)
    echo "Type or paste HTML below, then press Ctrl+D:"
    HTML_CONTENT="$(cat)"
    [[ -z "$HTML_CONTENT" ]] && HTML_CONTENT="<h1>Welcome to ${DOMAIN}</h1>"
    ;;
  3|*)
    HTML_CONTENT="<h1>Welcome to ${DOMAIN}</h1>"
    ;;
esac

# 3. Ask for TLS certificate chain and private key paths
echo ""
read -rp "Path to full chain certificate [/etc/ssl/ditiss/fullchain.crt]: " CERT_FILE
CERT_FILE="${CERT_FILE:-/etc/ssl/ditiss/fullchain.crt}"

read -rp "Path to private key [/etc/ssl/ditiss/serverca.key]: " KEY_FILE
KEY_FILE="${KEY_FILE:-/etc/ssl/ditiss/serverca.key}"

if [[ ! -s "$CERT_FILE" ]]; then
  echo "Error: Certificate file not found or empty: $CERT_FILE"
  exit 1
fi

if [[ ! -s "$KEY_FILE" ]]; then
  echo "Error: Private key file not found or empty: $KEY_FILE"
  exit 1
fi

# Verify key and certificate match before reloading Apache
CERT_MOD="$(openssl x509 -noout -modulus -in "$CERT_FILE" | openssl md5)"
KEY_MOD="$(openssl rsa -noout -modulus -in "$KEY_FILE" | openssl md5)"
if [[ "$CERT_MOD" != "$KEY_MOD" ]]; then
  echo "Error: Certificate and private key modulus do not match!"
  exit 1
fi

# 4. Prepare web root, content, and VirtualHost config
SAFE_NAME="${DOMAIN//[^a-zA-Z0-9.-]/_}"
WEB_ROOT="/var/www/${SAFE_NAME}"
CONF_FILE="/etc/apache2/sites-available/${SAFE_NAME}.conf"

mkdir -p "$WEB_ROOT"
printf '%s\n' "$HTML_CONTENT" > "${WEB_ROOT}/index.html"
chown -R www-data:www-data "$WEB_ROOT"
chmod -R 755 "$WEB_ROOT"

chmod 600 "$KEY_FILE"
chmod 644 "$CERT_FILE"

a2enmod ssl headers rewrite >/dev/null

SERVER_ALIAS_LINE=""
if [[ -n "${ALIASES// /}" ]]; then
  SERVER_ALIAS_LINE="    ServerAlias ${ALIASES}"
fi

cat > "$CONF_FILE" <<VHOST
<VirtualHost *:443>
    ServerName ${DOMAIN}
${SERVER_ALIAS_LINE}
    DocumentRoot ${WEB_ROOT}

    SSLEngine on
    SSLCertificateFile ${CERT_FILE}
    SSLCertificateKeyFile ${KEY_FILE}

    <Directory ${WEB_ROOT}>
        Options Indexes FollowSymLinks
        AllowOverride All
        Require all granted
    </Directory>
</VirtualHost>

<VirtualHost *:80>
    ServerName ${DOMAIN}
${SERVER_ALIAS_LINE}
    Redirect permanent / https://${DOMAIN}/
</VirtualHost>
VHOST

# 5. Map domain in /etc/hosts if not already present
for host in "$DOMAIN" $ALIASES; do
  if ! grep -qw "$host" /etc/hosts; then
    echo "127.0.0.1 ${host}" >> /etc/hosts
  fi
done

# 6. Enable site, test syntax, and reload Apache
a2dissite 000-default.conf default-ssl.conf >/dev/null 2>&1 || true
a2ensite "${SAFE_NAME}.conf" >/dev/null
apache2ctl configtest
systemctl restart apache2

echo ""
echo "=== Done ==="
echo "Domain:       https://${DOMAIN}"
echo "DocumentRoot: ${WEB_ROOT}/index.html"
echo "Config file:  ${CONF_FILE}"
echo "Test command: curl -v https://${DOMAIN}"
EOF

chmod +x ~/pkilab/host_apache.sh
sudo ~/pkilab/host_apache.sh
```

*(Verification: Answer the prompts for your domain and HTML content; confirm `apache2ctl configtest` prints `Syntax OK` and `systemctl is-active apache2` prints `active`.)*

---

## Step 9: Check Ubuntu IP & Map Domain on Windows Client *(Optional)*

The script automatically adds your domain to Ubuntu's `/etc/hosts`. To test from a Windows browser:

1. Find your Ubuntu IP address:

   ```bash
   ip -4 addr show
   ```

2. On **Windows (Admin PowerShell)**, map the Ubuntu IP to your domain *(replace `192.168.74.189` with your Ubuntu IP)*:

   ```powershell
   Add-Content -Path C:\Windows\System32\drivers\etc\hosts -Value "192.168.74.189 www.cdac.ac.in cdac.ac.in"
   ipconfig /flushdns
   ```

---

## Step 10: Trust `rootca.crt` (Ubuntu, Windows `certmgr.msc` & Firefox)

Only import **`rootca.crt`** (the Root CA certificate)—never import `serverca.key`. Without `rootca.crt` trusted, browsers show a **"Your connection is not private"** warning.

### Ubuntu (CLI)
*(File must end in `.crt` inside `/usr/local/share/ca-certificates/`.)*

```bash
sudo cp ~/pkilab/rootca.crt /usr/local/share/ca-certificates/ditiss-rootca.crt
sudo update-ca-certificates
```

*(Verification: `sudo update-ca-certificates` reports `1 added`.)*

### Windows Browsers (Chrome, Edge, Brave) via `certmgr.msc`
1. Copy `~/pkilab/rootca.crt` from Ubuntu to your Windows machine (e.g., `Desktop`).
2. Press **Win + R**, type `certmgr.msc`, and press **Enter**.
3. In the left panel, click **Trusted Root Certification Authorities** → right-click **Certificates** → select **All Tasks** → **Import...**
4. Click **Next**, browse to and select **`rootca.crt`**, and click **Next** → **Next** → **Finish** (click **Yes** if a security prompt appears).
5. **Close and reopen your browser** so it picks up the new trust entry.

### Firefox *(Uses its own certificate store)*
1. Open Firefox **Settings** → search **Certificates** → click **View Certificates...**
2. Open the **Authorities** tab → click **Import...** → select `rootca.crt`.
3. Check **Trust this CA to identify websites** → click **OK**.

---

## Step 11: Test Website & TLS Chain

```bash
# 1. Test HTTPS trust and custom HTML content (Expected: SSL certificate verify ok)
curl -v https://www.cdac.ac.in

# 2. Test HTTP to HTTPS redirect (Expected: 301 Moved Permanently -> https://www.cdac.ac.in/)
curl -I http://www.cdac.ac.in

# 3. Inspect TLS handshake & full certificate chain
openssl s_client -connect www.cdac.ac.in:443 -servername www.cdac.ac.in -showcerts
```

**Browser Check:**
1. Open `https://www.cdac.ac.in` → Secure padlock with no certificate warnings, displaying the content you entered in Step 8.
2. Inspect certificate path → `rootca` → `subca` → `www.cdac.ac.in`.
3. Open `http://www.cdac.ac.in` → Automatically redirects to `https://www.cdac.ac.in/`.

---

## Step 12: Revoke Server Certificate & Verify CRL *(If asked)*

### In XCA GUI
1. **Certificates** tab → Right-click `serverca` → **Revoke** → Select reason → **OK**.
2. Right-click `subca` → **CA** → **Generate CRL** → **OK**.
3. **Revocation lists** tab → Select CRL → **Export** → **PEM** → Save as `~/pkilab/crl.pem`.

### Verify in Terminal

```bash
cd ~/pkilab
cat rootca.crt subca.crt > chain.crt

# Expected: error 23 at 0 depth lookup: certificate revoked
openssl verify -crl_check -CAfile chain.crt -CRLfile crl.pem serverca.crt
```
