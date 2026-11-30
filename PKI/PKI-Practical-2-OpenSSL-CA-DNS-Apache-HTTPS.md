# Site Security with OpenSSL: Root CA → Sub CA → HTTPS Website

Site: `https://www.boomshakalaka.in`
Server: Linux `192.168.142.142` (`shubham`)
Client: Windows 11

```
rootCA11 ──signs──► subCA11 ──signs──► www.boomshakalaka.in
```

---

## Pre-Flight Check (Server)

```bash
# verify RHEL/CentOS OS and SELinux mode
cat /etc/redhat-release && getenforce

# verify user, sudo access, and server IP (192.168.142.142)
whoami && sudo -v
ip -4 addr show

# verify system date/time so certificates are valid
date
```

---

## Step 1: Folder Structure (Server)

```bash
# create folders for rootca, subca, and web
mkdir -p ~/pKI/{rootca,subca,web}/{certs,csr,private}

# restrict access to private key folders
chmod 700 ~/pKI/{rootca,subca,web}/private

# verify folder tree
ls -R ~/pKI
```

---

## Step 2: Root CA (Server)

```bash
# enter rootca directory
cd ~/pKI/rootca

# generate root private key
openssl genrsa -out private/rootCA11.key 2048

# generate self-signed root certificate (10 years)
openssl req -x509 -new -nodes -key private/rootCA11.key \
  -sha256 -days 3650 -out certs/rootCA11.crt \
  -subj "/C=IN/ST=MH/L=Pune/O=CDAC/OU=ACTS/CN=rootCA11" \
  -addext "basicConstraints=critical,CA:TRUE" \
  -addext "keyUsage=critical,keyCertSign,cRLSign" \
  -addext "subjectKeyIdentifier=hash"

# verify Subject and Issuer are both rootCA11
openssl x509 -in certs/rootCA11.crt -noout -subject -issuer -dates
```

---

## Step 3: Sub CA (Server)

```bash
# enter subca directory
cd ~/pKI/subca

# generate sub CA private key
openssl genrsa -out private/subCA11.key 2048

# generate sub CA certificate signing request (CSR)
openssl req -new -key private/subCA11.key -out csr/subCA11.csr \
  -subj "/C=IN/ST=MH/L=Pune/O=CDAC/OU=ACTS/CN=subCA11"

# create sub CA extensions file (pathlen:0 prevents creating deeper CAs)
cat > subca_ext.cnf <<'EOF'
basicConstraints=critical,CA:TRUE,pathlen:0
keyUsage=critical,keyCertSign,cRLSign
subjectKeyIdentifier=hash
authorityKeyIdentifier=keyid,issuer
EOF

# sign sub CA CSR using Root CA (5 years)
openssl x509 -req -in csr/subCA11.csr \
  -CA ../rootca/certs/rootCA11.crt \
  -CAkey ../rootca/private/rootCA11.key \
  -CAcreateserial -out certs/subCA11.crt \
  -days 1825 -sha256 -extfile subca_ext.cnf

# verify sub CA certificate against Root CA (Expected: OK)
openssl verify -CAfile ../rootca/certs/rootCA11.crt certs/subCA11.crt
```

---

## Step 4: Website Certificate (Server)

```bash
# enter web directory
cd ~/pKI/web

# generate website private key
openssl genrsa -out private/boomshakalaka.key 2048

# generate website CSR
openssl req -new -key private/boomshakalaka.key -out csr/boomshakalaka.csr \
  -subj "/C=IN/ST=MH/L=Pune/O=CDAC/OU=ACTS/CN=www.boomshakalaka.in"

# create server extensions file with Subject Alternative Names (SAN)
cat > server_ext.cnf <<'EOF'
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
subjectKeyIdentifier=hash
authorityKeyIdentifier=keyid,issuer
subjectAltName=@alt_names

[alt_names]
DNS.1=www.boomshakalaka.in
DNS.2=boomshakalaka.in
EOF

# sign website CSR using Sub CA (1 year)
openssl x509 -req -in csr/boomshakalaka.csr \
  -CA ../subca/certs/subCA11.crt \
  -CAkey ../subca/private/subCA11.key \
  -CAcreateserial -out certs/boomshakalaka.crt \
  -days 365 -sha256 -extfile server_ext.cnf
```

---

## Step 5: Fullchain and Verify (Server)

```bash
# enter web directory
cd ~/pKI/web

# combine server certificate and sub CA certificate (server first, then sub)
cat certs/boomshakalaka.crt ../subca/certs/subCA11.crt > certs/fullchain.crt

# verify complete trust chain and hostname (Expected: OK)
openssl verify -CAfile ../rootca/certs/rootCA11.crt \
  -untrusted ../subca/certs/subCA11.crt \
  -purpose sslserver -verify_hostname www.boomshakalaka.in \
  certs/boomshakalaka.crt

# verify issuer and SAN details
openssl x509 -in certs/boomshakalaka.crt -noout -subject -issuer -dates -ext subjectAltName
```

---

## Step 6: DNS with BIND (Server)

```bash
# install BIND DNS server and utilities
sudo dnf install -y bind bind-utils

# create forward lookup zone file for boomshakalaka.in
sudo tee /var/named/db.boomshakalaka.in > /dev/null <<'EOF'
$TTL    604800
@   IN  SOA ns.boomshakalaka.in. root.boomshakalaka.in. (
            2          ; Serial
            604800     ; Refresh
            86400      ; Retry
            2419200    ; Expire
            604800 )   ; Negative Cache TTL
;
@    IN  NS    ns.boomshakalaka.in.
@    IN  A     192.168.142.142
ns   IN  A     192.168.142.142
www  IN  A     192.168.142.142
EOF

# set ownership, permissions, and SELinux context on zone file
sudo chown root:named /var/named/db.boomshakalaka.in
sudo chmod 640 /var/named/db.boomshakalaka.in
sudo restorecon -v /var/named/db.boomshakalaka.in

# allow BIND to listen and answer queries from the network
sudo sed -i -E 's/listen-on port 53 \{[^}]+\};/listen-on port 53 { any; };/' /etc/named.conf
sudo sed -i -E 's/allow-query\s+\{[^}]+\};/allow-query { any; };/' /etc/named.conf

# register zone in /etc/named.conf (idempotent)
if ! grep -q 'zone "boomshakalaka.in"' /etc/named.conf; then
sudo tee -a /etc/named.conf > /dev/null <<'EOF'

zone "boomshakalaka.in" {
    type master;
    file "db.boomshakalaka.in";
};
EOF
fi

# validate BIND configuration and zone syntax
sudo named-checkconf
sudo named-checkzone boomshakalaka.in /var/named/db.boomshakalaka.in

# enable and start DNS service
sudo systemctl enable --now named

# allow DNS in firewall
sudo firewall-cmd --permanent --add-service=dns
sudo firewall-cmd --reload

# test DNS resolution (Expected: 192.168.142.142)
dig @192.168.142.142 www.boomshakalaka.in
```

---

## Step 7: Apache HTTPS (Server)

```bash
# install Apache web server and SSL module
sudo dnf install -y httpd mod_ssl

# create system SSL directory and copy fullchain and key
sudo mkdir -p /etc/pki/boomshakalaka
sudo cp ~/pKI/web/certs/fullchain.crt       /etc/pki/boomshakalaka/
sudo cp ~/pKI/web/private/boomshakalaka.key /etc/pki/boomshakalaka/

# secure permissions and SELinux labels
sudo chown root:root /etc/pki/boomshakalaka/fullchain.crt /etc/pki/boomshakalaka/boomshakalaka.key
sudo chmod 644 /etc/pki/boomshakalaka/fullchain.crt
sudo chmod 600 /etc/pki/boomshakalaka/boomshakalaka.key
sudo restorecon -Rv /etc/pki/boomshakalaka

# disable default _default_:443 VirtualHost to avoid certificate conflicts
sudo sed -i 's/^<VirtualHost _default_:443>/#<VirtualHost _default_:443>/' /etc/httpd/conf.d/ssl.conf
sudo sed -i 's/^<\/VirtualHost>/#<\/VirtualHost>/' /etc/httpd/conf.d/ssl.conf

# create HTTPS VirtualHost configuration
sudo tee /etc/httpd/conf.d/boomshakalaka-ssl.conf > /dev/null <<'EOF'
<VirtualHost *:443>
    ServerName www.boomshakalaka.in
    ServerAlias boomshakalaka.in
    DocumentRoot /var/www/html

    SSLEngine on
    SSLCertificateFile    /etc/pki/boomshakalaka/fullchain.crt
    SSLCertificateKeyFile /etc/pki/boomshakalaka/boomshakalaka.key
</VirtualHost>
EOF

# create website index page
echo "<h1>Welcome to boomshakalaka.in</h1>" | sudo tee /var/www/html/index.html > /dev/null
sudo restorecon -Rv /var/www/html

# validate Apache configuration (Expected: Syntax OK)
sudo httpd -t

# enable, restart, and verify Apache is listening on port 443
sudo systemctl enable --now httpd
sudo systemctl restart httpd
sudo ss -tlnp | grep 443

# allow HTTPS and SSH in firewall
sudo firewall-cmd --permanent --add-service=https
sudo firewall-cmd --permanent --add-service=ssh
sudo firewall-cmd --reload

# test TLS handshake locally on server (Expected: Verify return code: 0 (ok))
openssl s_client -connect 192.168.142.142:443 -servername www.boomshakalaka.in \
  -CAfile ~/pKI/rootca/certs/rootCA11.crt </dev/null 2>/dev/null | grep -E "subject|issuer|Verify return code"
```

---

## Step 8: Copy Root CA to Windows

**On Server:**

```bash
# ensure SSH service is running for scp
sudo dnf install -y openssh-server
sudo systemctl enable --now sshd

# copy root certificate to home directory
cp ~/pKI/rootca/certs/rootCA11.crt ~/rootCA11.crt
```

**On Windows (PowerShell):**

```powershell
# download rootCA11.crt to Windows Downloads folder
scp shubham@192.168.142.142:/home/shubham/rootCA11.crt $env:USERPROFILE\Downloads\
```

---

## Step 9: Trust Root CA on Windows (PowerShell as Admin)

```powershell
# import rootCA11.crt into Windows Trusted Root Certification Authorities
certutil -addstore -f "Root" "$env:USERPROFILE\Downloads\rootCA11.crt"
```

---

## Step 10: Name Resolution on Windows (PowerShell as Admin)

```powershell
# map domain names to server IP in Windows hosts file
Add-Content -Path C:\Windows\System32\drivers\etc\hosts -Value "192.168.142.142    www.boomshakalaka.in boomshakalaka.in"

# flush DNS cache and verify ping
ipconfig /flushdns
ping www.boomshakalaka.in
```

---

## Step 11: Test HTTPS on Windows (PowerShell)

```powershell
# verify TCP port 443 connectivity (Expected: TcpTestSucceeded : True)
Test-NetConnection www.boomshakalaka.in -Port 443

# verify HTTPS response and certificate chain
curl.exe -v --ssl-revoke-best-effort https://www.boomshakalaka.in
```

Open `https://www.boomshakalaka.in` in browser → confirm padlock icon and chain: `rootCA11` → `subCA11` → `www.boomshakalaka.in`.