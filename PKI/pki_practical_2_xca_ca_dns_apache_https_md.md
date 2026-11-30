# Site Security with XCA (GUI)

Site: `www.cdac.ac.in` *(replace with your exam domain)*

```
DITISS Root CA ──signs──► DITISS Sub CA ──signs──► www.cdac.ac.in
```

## Step 1: Install Tools & Open Firewall

```bash
# 1. Install EPEL repo and required packages (OpenSSL, XCA, Apache, SSL)
sudo dnf install -y epel-release
sudo dnf install -y openssl xca httpd mod_ssl

# 2. Start Apache now and on boot
sudo systemctl enable --now httpd

# 3. Allow HTTP (80) & HTTPS (443) in firewall
sudo firewall-cmd --permanent --add-service=http --add-service=https
sudo firewall-cmd --reload

# 4. Create folders for exported files and XCA database
mkdir -p ~/pkilab ~/testxca
```

## Step 2: Create XCA Database

1. Open terminal and run `xca`
2. **File → New Database**
3. Save inside `~/testxca` as `ditiss`
4. Leave password **empty** → **OK**

## Step 3: Create Root CA

**1. Make Key:**
* **Private Keys** tab → **New Key** → Name: `root` | Type: `RSA` | Size: `4096` → **Create**

**2. Make Certificate:**
* **Certificates** tab → **New Certificate**
* **Source:** Self-signed | Algorithm: `SHA 256` | Template: `[default] CA` → Click **Apply extensions**
* **Subject:** Country: `IN` | Org: `CDAC` | Common Name: `DITISS Root CA` | Key: `root`
* **Extensions:** Type: `Certification Authority` | Time: `10 years` → Click **Apply**
* **Key usage:** Check `Certificate Sign` & `CRL Sign` → **OK**

## Step 4: Create Sub CA

**1. Make Key:**
* **Private Keys** tab → **New Key** → Name: `sub` | Type: `RSA` | Size: `2048` → **Create**

**2. Make Certificate:**
* **Certificates** tab → **New Certificate**
* **Source:** Sign with `DITISS Root CA` | Template: `[default] CA` → Click **Apply extensions**
* **Subject:** Common Name: `DITISS Sub CA` | Key: `sub`
* **Extensions:** Type: `Certification Authority` | Path length: `0` | Time: `5 years` → Click **Apply**
* **Key usage:** Check `Certificate Sign` & `CRL Sign` → **OK**

*(Check: `DITISS Sub CA` now appears nested under `DITISS Root CA`)*

## Step 5: Create Server Certificate

**1. Make Key:**
* **Private Keys** tab → **New Key** → Name: `server` | Type: `RSA` | Size: `2048` → **Create**

**2. Make Certificate:**
* **Certificates** tab → **New Certificate**
* **Source:** Sign with `DITISS Sub CA` | Template: `[default] TLS_server` → Click **Apply extensions** *(Do this first!)*
* **Subject:** Common Name: `www.cdac.ac.in` | Key: `server`
* **Extensions:** Type: `End Entity` | Time: `1 year` → Click **Apply**
* **Subject Alternative Name (SAN):** `DNS:www.cdac.ac.in, DNS:cdac.ac.in`
* **Key usage:** Check `Digital Signature`, `Key Encipherment`, `TLS Web Server Authentication` → **OK**

## Step 6: Export Files to `~/pkilab`

| Tab | Item | Format | Save As |
| :--- | :--- | :--- | :--- |
| **Certificates** | `DITISS Root CA` | PEM | `~/pkilab/root.crt` |
| **Certificates** | `DITISS Sub CA` | PEM | `~/pkilab/sub.crt` |
| **Certificates** | `www.cdac.ac.in` | PEM | `~/pkilab/server.crt` |
| **Certificates** | `www.cdac.ac.in` | PEM chain | `~/pkilab/fullchain.crt` |
| **Private Keys** | `server` | PEM private (no password) | `~/pkilab/server.key` |

## Step 7: Verify Exported Files

```bash
cd ~/pkilab

# Check trust chain (Expected: server.crt: OK)
openssl verify -CAfile root.crt -untrusted sub.crt server.crt

# Check SAN domains & CA:FALSE on server cert
openssl x509 -in fullchain.crt -noout -ext subjectAltName,basicConstraints

# Check CA:TRUE on root cert
openssl x509 -in root.crt -noout -ext basicConstraints
```

## Step 8: Configure Apache (`httpd`) for HTTPS

```bash
cd ~/pkilab

# 1. Copy certs & key to /etc/ssl/ditiss and secure the private key
sudo mkdir -p /etc/ssl/ditiss
sudo cp fullchain.crt server.key /etc/ssl/ditiss/
sudo chmod 600 /etc/ssl/ditiss/server.key
sudo restorecon -Rv /etc/ssl/ditiss

# 2. Create website homepage
sudo mkdir -p /var/www/cdac
echo "<h1>Welcome to DITISS</h1>" | sudo tee /var/www/cdac/index.html
sudo restorecon -Rv /var/www/cdac

# 3. Configure Apache VirtualHost (HTTPS on 443 + HTTP redirect on 80)
sudo tee /etc/httpd/conf.d/cdac.conf > /dev/null <<'EOF'
<VirtualHost *:443>
    ServerName www.cdac.ac.in
    ServerAlias cdac.ac.in
    DocumentRoot /var/www/cdac
    SSLEngine on
    SSLCertificateFile /etc/ssl/ditiss/fullchain.crt
    SSLCertificateKeyFile /etc/ssl/ditiss/server.key
</VirtualHost>
<VirtualHost *:80>
    ServerName www.cdac.ac.in
    ServerAlias cdac.ac.in
    Redirect permanent / https://www.cdac.ac.in/
</VirtualHost>
EOF

# 4. Check syntax (must say: Syntax OK) and reload Apache
sudo apachectl configtest
sudo systemctl reload httpd
```

## Step 9: Map Domain Name to IP

**On CentOS Server:**

```bash
# Map domain to localhost & display server IP for Windows
echo "127.0.0.1 www.cdac.ac.in cdac.ac.in" | sudo tee -a /etc/hosts
ip -4 addr show
```

**On Windows (Admin PowerShell):** *(Replace `192.168.56.10` with CentOS IP)*

```powershell
Add-Content -Path C:\Windows\System32\drivers\etc\hosts -Value "192.168.56.10 www.cdac.ac.in cdac.ac.in"
ipconfig /flushdns
```

## Step 10: Trust Root CA (`root.crt` only)

* **CentOS (CLI):**
  ```bash
  sudo cp ~/pkilab/root.crt /etc/pki/ca-trust/source/anchors/ditiss-root.crt
  sudo update-ca-trust
  ```

* **Firefox:** Settings → Privacy & Security → Certificates → View Certificates → Authorities → Import `root.crt` → Check *Trust this CA to identify websites*

* **Windows (Chrome/Edge):** Double-click `root.crt` → Install Certificate → **Local Machine** → **Trusted Root Certification Authorities** → Restart browser

## Step 11: Test Website & Certificate

```bash
# 1. Test HTTPS with curl (Expected: SSL certificate verify ok)
curl -v https://www.cdac.ac.in

# 2. Check TLS handshake (Expected: Verify return code: 0 (ok))
openssl s_client -connect www.cdac.ac.in:443 -servername www.cdac.ac.in -showcerts
```

**Browser Check:**
1. Open `https://www.cdac.ac.in` → Padlock appears, no warnings.
2. Click Padlock → Certificate shows: `DITISS Root CA > DITISS Sub CA > www.cdac.ac.in`.
3. Open `http://www.cdac.ac.in` → Redirects automatically to `https://`.

## Step 12: Revoke Server Certificate *(If asked)*

**In XCA GUI:**
1. **Certificates** tab → Right-click `www.cdac.ac.in` → **Revoke** → Pick reason → **OK**
2. Right-click `DITISS Sub CA` → **CA** → **Generate CRL** → **OK**
3. **Revocation lists** tab → Select CRL → **Export** → `PEM` → Save as `~/pkilab/crl.pem`

**Verify in Terminal:**

```bash
cd ~/pkilab
cat root.crt sub.crt > chain.crt

# Expected: certificate revoked
openssl verify -crl_check -CAfile chain.crt -CRLfile crl.pem server.crt
```