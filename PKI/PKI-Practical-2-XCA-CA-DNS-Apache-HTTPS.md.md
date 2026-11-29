# Site Security with XCA (GUI)

Site: `www.cdac.ac.in` (replace with the name given in the exam)

```
DITISS Root CA ──signs──► DITISS Sub CA ──signs──► www.cdac.ac.in
```

---

## Step 1: Install everything

```bash
# update the package list
sudo apt update

# install OpenSSL, XCA, Apache, curl and the SSH server
sudo apt install -y openssl xca apache2 curl openssh-server

# turn on the SSL module in Apache
sudo a2enmod ssl

# open ports 80 and 443 in the firewall
sudo ufw allow 'Apache Full'

# make the working folders
mkdir -p ~/pkilab ~/testxca

# check: each line should print a version
openssl version
xca --version
apache2ctl -v
curl --version | head -1
```

---

## Step 2: Create the XCA database

1. Open `xca` from the application menu (or run `xca` in the terminal)
2. File → New Database
3. Choose `~/testxca`, name it `ditiss` → Save
4. Leave the password empty → OK

Tabs used: Private Keys, Certificates, Revocation lists.

---

## Step 3: Root CA

**Key**
1. Private Keys tab → New Key
2. Name `root`, Type RSA, Size 4096 → Create

**Certificate**
1. Certificates tab → New Certificate
2. Source tab: Create a self signed certificate, Signature algorithm SHA 256
3. Template: [default] CA → Apply extensions
4. Subject tab: Country `IN`, Organisation `CDAC`, Common name `DITISS Root CA`
5. Private key: `root`
6. Extensions tab: Type Certification Authority, Time range 10 years → Apply
7. Key usage tab: Certificate Sign, CRL Sign
8. OK

---

## Step 4: Sub CA

**Key**
1. Private Keys tab → New Key
2. Name `sub`, Type RSA, Size 2048 → Create

**Certificate**
1. Certificates tab → New Certificate
2. Source tab: Use this Certificate for signing → `DITISS Root CA`
3. Template: [default] CA → Apply extensions
4. Subject tab: Common name `DITISS Sub CA`
5. Private key: `sub`
6. Extensions tab: Type Certification Authority, path length `0`, Time range 5 years → Apply
7. Key usage tab: Certificate Sign, CRL Sign
8. OK

Check: the Sub CA now appears under the Root CA in the Certificates tab.

---

## Step 5: Server certificate

**Key**
1. Private Keys tab → New Key
2. Name `server`, Type RSA, Size 2048 → Create

**Certificate**
1. Certificates tab → New Certificate
2. Source tab: Use this Certificate for signing → `DITISS Sub CA`
3. Template: [default] TLS_server → Apply extensions
4. Subject tab: Common name `www.cdac.ac.in`
5. Private key: `server`
6. Extensions tab: Type End Entity, Time range 1 year → Apply
7. Subject alternative name: `DNS:www.cdac.ac.in, DNS:cdac.ac.in`
8. Key usage tab: Digital Signature, Key Encipherment, TLS Web Server Authentication
9. OK

Apply the template (step 3) before typing the SAN (step 7). Applying it afterwards can erase the SAN.

---

## Step 6: Export the files to `~/pkilab`

| # | Where | Export as | Save as |
|---|---|---|---|
| 1 | Certificates → `DITISS Root CA` | PEM | `~/pkilab/root.crt` |
| 2 | Certificates → `DITISS Sub CA` | PEM | `~/pkilab/sub.crt` |
| 3 | Certificates → `www.cdac.ac.in` | PEM | `~/pkilab/server.crt` |
| 4 | Certificates → `www.cdac.ac.in` | PEM chain | `~/pkilab/fullchain.crt` |
| 5 | Private Keys → `server` | PEM private, no password | `~/pkilab/server.key` |

---

## Step 7: Verify the files

```bash
cd ~/pkilab

# chain (expected: server.crt: OK)
openssl verify -CAfile root.crt -untrusted sub.crt server.crt

# server: DNS names and CA:FALSE
openssl x509 -in fullchain.crt -noout -ext subjectAltName,basicConstraints

# root: CA:TRUE
openssl x509 -in root.crt -noout -ext basicConstraints
```

---

## Step 8: Deploy the website on Apache

```bash
cd ~/pkilab

# copy the certificate and key for Apache
sudo mkdir -p /etc/ssl/ditiss
sudo cp fullchain.crt server.key /etc/ssl/ditiss/
sudo chmod 600 /etc/ssl/ditiss/server.key

# home page
sudo mkdir -p /var/www/cdac
echo "<h1>Welcome to DITISS</h1>" | sudo tee /var/www/cdac/index.html

# site file: HTTPS on port 443, http redirects to https
sudo tee /etc/apache2/sites-available/cdac.conf > /dev/null <<'EOF'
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

# enable the site, check, reload (configtest must say: Syntax OK)
sudo a2ensite cdac.conf
sudo apache2ctl configtest
sudo systemctl reload apache2
```

---

## Step 9: Name resolution

**On the server**

```bash
# site name = this machine
echo "127.0.0.1 www.cdac.ac.in cdac.ac.in" | sudo tee -a /etc/hosts

# note the server IP for Windows
ip -4 addr show
```

**On Windows** (PowerShell as Administrator; replace `192.168.56.10` with the server IP)

```powershell
Add-Content -Path C:\Windows\System32\drivers\etc\hosts -Value "192.168.56.10 www.cdac.ac.in cdac.ac.in"
ipconfig /flushdns
ping www.cdac.ac.in
```

---

## Step 10: Trust the Root CA (import only `root.crt`)

| Client | Steps |
|---|---|
| Firefox | Settings → Privacy & Security → Certificates → View Certificates → Authorities → Import `root.crt` → tick *Trust this CA to identify websites* |
| Chrome / Edge on Windows | Double-click `root.crt` → Install Certificate → Local Machine → Trusted Root Certification Authorities → restart the browser |
| Ubuntu (curl, wget, openssl) | Run the commands below |

```bash
sudo cp ~/pkilab/root.crt /usr/local/share/ca-certificates/ditiss-root.crt
sudo update-ca-certificates
```

---

## Step 11: Test

```bash
# expected: SSL certificate verify ok
curl -v https://www.cdac.ac.in

# expected: Verify return code: 0 (ok), two certificates shown
openssl s_client -connect www.cdac.ac.in:443 -servername www.cdac.ac.in -showcerts
```

Browser:
1. Open `https://www.cdac.ac.in`: padlock, no warning
2. Padlock → certificate: `DITISS Root CA > DITISS Sub CA > www.cdac.ac.in`
3. Open `http://www.cdac.ac.in`: it redirects to `https`

---

## Step 12: Revoke the server certificate (if asked)

**In XCA**
1. Certificates tab → right-click `www.cdac.ac.in` → Revoke → choose a reason → OK
2. Right-click `DITISS Sub CA` → CA → Generate CRL → OK
3. Revocation lists tab → select the new CRL → Export → PEM → save as `~/pkilab/crl.pem`

**Check**

```bash
cd ~/pkilab
cat root.crt sub.crt > chain.crt

# expected: certificate revoked
openssl verify -crl_check -CAfile chain.crt -CRLfile crl.pem server.crt
```
