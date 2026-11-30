# Site Security with OpenSSL: Root CA → Sub CA → HTTPS Website

Site: `https://www.boomshakalaka.in`
Server: Linux `192.168.142.142` (CA + DNS + Apache), logged in as normal user `shubham`
Client: Windows 11

```
rootCA11 ──signs──► subCA11 ──signs──► www.boomshakalaka.in
```

**Rules for this guide**

- Steps 1–5 (certificates) run as `shubham` in `~/pKI`. No `sudo` needed.
- Steps 6–8 change system files, so they use `sudo`.
- Do not use `sudo -i` or `su`: `~/pKI` would become `/root/pKI` and the files would not be found.
- `sudo` does not apply to `>` and `>>`, so files in `/etc` are written with `sudo tee`.
- Type website names as plain text: `www.boomshakalaka.in` (not as a link).

---

## Step 1: Folder structure (Server)

**What we do:** make separate folders for Root CA, Sub CA and website.

```bash
# make 9 folders: rootca/subca/web, each with certs, csr, private
mkdir -p ~/pKI/{rootca,subca,web}/{certs,csr,private}

# only the owner can open the private (key) folders
chmod 700 ~/pKI/{rootca,subca,web}/private

# show all folders to check
ls -R ~/pKI
```

---

## Step 2: Root CA (Server)

**What we do:** make the root key, then a self-signed root certificate (10 years).

```bash
# go into the root CA folder
cd ~/pKI/rootca

# make the root private key
openssl genrsa -out private/rootCA11.key 2048

# make the root certificate, signed by its own key (self-signed)
# -x509 = make a certificate directly, -days 3650 = 10 years
# CA:TRUE = this certificate is a CA, keyCertSign = it can sign certificates
openssl req -x509 -new -nodes -key private/rootCA11.key \
  -sha256 -days 3650 -out certs/rootCA11.crt \
  -subj "/C=IN/ST=MH/L=Pune/O=CDAC/OU=ACTS/CN=rootCA11" \
  -addext "basicConstraints=critical,CA:TRUE" \
  -addext "keyUsage=critical,keyCertSign,cRLSign" \
  -addext "subjectKeyIdentifier=hash"

# check: Subject and Issuer must both be rootCA11
openssl x509 -in certs/rootCA11.crt -noout -subject -issuer -dates
```

---

## Step 3: Sub CA (Server)

**What we do:** make the sub CA key and request; the Root CA signs it (5 years).

```bash
# go into the sub CA folder
cd ~/pKI/subca

# make the sub CA private key
openssl genrsa -out private/subCA11.key 2048

# make the request (CSR): sub CA public key + its name
openssl req -new -key private/subCA11.key -out csr/subCA11.csr \
  -subj "/C=IN/ST=MH/L=Pune/O=CDAC/OU=ACTS/CN=subCA11"

# extension file: the sub CA is a CA, but cannot make more CAs (pathlen:0)
cat > subca_ext.cnf <<'EOF'
basicConstraints=critical,CA:TRUE,pathlen:0
keyUsage=critical,keyCertSign,cRLSign
subjectKeyIdentifier=hash
authorityKeyIdentifier=keyid,issuer
EOF

# Root CA signs the request, so the sub CA certificate is created (5 years)
# use -extfile (not -ext), otherwise the file is ignored
openssl x509 -req -in csr/subCA11.csr \
  -CA ../rootca/certs/rootCA11.crt \
  -CAkey ../rootca/private/rootCA11.key \
  -CAcreateserial -out certs/subCA11.crt \
  -days 1825 -sha256 -extfile subca_ext.cnf

# check: must say OK
openssl verify -CAfile ../rootca/certs/rootCA11.crt certs/subCA11.crt
```

Expected: `certs/subCA11.crt: OK`

---

## Step 4: Website certificate (Server)

**What we do:** make the website key and request; the Sub CA signs it (1 year). The site name goes in the SAN.

```bash
# go into the website folder
cd ~/pKI/web

# make the website private key
openssl genrsa -out private/boomshakalaka.key 2048

# make the request; CN must be the website name
openssl req -new -key private/boomshakalaka.key -out csr/boomshakalaka.csr \
  -subj "/C=IN/ST=MH/L=Pune/O=CDAC/OU=ACTS/CN=www.boomshakalaka.in"

# extension file: CA:FALSE = not a CA, serverAuth = for web server
# subjectAltName = the site name the browser checks (must match the URL)
cat > server_ext.cnf <<'EOF'
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
subjectKeyIdentifier=hash
authorityKeyIdentifier=keyid,issuer
subjectAltName=@alt_names

[alt_names]
DNS.1=www.boomshakalaka.in
EOF

# Sub CA signs the request, so the website certificate is created (1 year)
openssl x509 -req -in csr/boomshakalaka.csr \
  -CA ../subca/certs/subCA11.crt \
  -CAkey ../subca/private/subCA11.key \
  -CAcreateserial -out certs/boomshakalaka.crt \
  -days 365 -sha256 -extfile server_ext.cnf
```

---

## Step 5: Fullchain and verify (Server)

**What we do:** join server + sub certificate for Apache; verify the chain.

```bash
cd ~/pKI/web

# join website certificate + sub CA certificate (order: server first, then sub)
# Apache sends both, so the browser can reach the trusted root
cat certs/boomshakalaka.crt ../subca/certs/subCA11.crt > certs/fullchain.crt

# check the whole chain: root trusted, sub is the middle one, name matches
openssl verify -CAfile ../rootca/certs/rootCA11.crt \
  -untrusted ../subca/certs/subCA11.crt \
  -purpose sslserver -verify_hostname www.boomshakalaka.in \
  certs/boomshakalaka.crt

# check the details: issuer must be subCA11, SAN must show the site name
openssl x509 -in certs/boomshakalaka.crt -noout -subject -issuer -dates -ext subjectAltName
```

Expected: `certs/boomshakalaka.crt: OK`, `Issuer: CN = subCA11`, `DNS:www.boomshakalaka.in`

---

## Step 6: DNS with BIND (Server, uses sudo)

**What we do:** make the site name point to the server IP.

```bash
# install the DNS server and the dig tool
sudo dnf install -y bind bind-utils

# zone file: www.boomshakalaka.in = 192.168.142.142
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

# the DNS service must be able to read the zone file, with the right security label
sudo chown root:named /var/named/db.boomshakalaka.in
sudo chmod 640 /var/named/db.boomshakalaka.in
sudo restorecon -v /var/named/db.boomshakalaka.in

# by default the DNS server listens and answers only on localhost:
# add the server IP and the local network
sudo sed -i 's/listen-on port 53 { 127.0.0.1; };/listen-on port 53 { 127.0.0.1; 192.168.142.142; };/' /etc/named.conf
sudo sed -i 's|allow-query     { localhost; };|allow-query     { localhost; 192.168.142.0/24; };|' /etc/named.conf

# tell BIND to use this zone file (run this only once, or the zone is added twice)
sudo tee -a /etc/named.conf > /dev/null <<'EOF'

zone "boomshakalaka.in" {
    type master;
    file "db.boomshakalaka.in";
};
EOF

# check the config and the zone file for mistakes
sudo named-checkconf
sudo named-checkzone boomshakalaka.in /var/named/db.boomshakalaka.in

# start the DNS server now and at every boot
sudo systemctl enable --now named

# open DNS in the firewall
sudo firewall-cmd --permanent --add-service=dns
sudo firewall-cmd --reload

# ask our DNS for the site name
dig @192.168.142.142 www.boomshakalaka.in
```

Expected: `OK`, and `192.168.142.142` in the ANSWER section.

---

## Step 7: Apache HTTPS (Server, uses sudo)

**What we do:** install Apache, copy the files, create the HTTPS site, enable it.

```bash
# install the web server and its SSL module
sudo dnf install -y httpd mod_ssl

# copy only the needed files to a safe system folder
sudo mkdir -p /etc/pki/boomshakalaka
sudo cp ~/pKI/web/certs/fullchain.crt       /etc/pki/boomshakalaka/
sudo cp ~/pKI/web/private/boomshakalaka.key /etc/pki/boomshakalaka/

# certificate readable by all, private key readable only by root
sudo chown root:root /etc/pki/boomshakalaka/fullchain.crt /etc/pki/boomshakalaka/boomshakalaka.key
sudo chmod 644 /etc/pki/boomshakalaka/fullchain.crt
sudo chmod 600 /etc/pki/boomshakalaka/boomshakalaka.key

# set the correct security labels so Apache is allowed to read them
sudo restorecon -Rv /etc/pki/boomshakalaka

# HTTPS site file: port 443, SSL on, certificate = fullchain, key = private key
# (the mod_ssl package already provides "Listen 443", so it is not added here)
sudo tee /etc/httpd/conf.d/boomshakalaka-ssl.conf > /dev/null <<'EOF'
<VirtualHost *:443>
    ServerName www.boomshakalaka.in
    DocumentRoot /var/www/html

    SSLEngine on
    SSLCertificateFile    /etc/pki/boomshakalaka/fullchain.crt
    SSLCertificateKeyFile /etc/pki/boomshakalaka/boomshakalaka.key
</VirtualHost>
EOF

# home page of the site
echo "<h1>Welcome to boomshakalaka.in</h1>" | sudo tee /var/www/html/index.html > /dev/null
sudo restorecon -Rv /var/www/html

# check the config: must say Syntax OK
sudo httpd -t

# start Apache now and at every boot, then confirm it is listening on port 443
sudo systemctl enable --now httpd
sudo systemctl restart httpd
sudo ss -tlnp | grep 443

# open the firewall: HTTPS and SSH (SSH is needed for scp in Step 8)
sudo firewall-cmd --permanent --add-service=https
sudo firewall-cmd --permanent --add-service=ssh
sudo firewall-cmd --reload
sudo firewall-cmd --list-services
```

Test on the server (no sudo):

```bash
# connect to our own site and check the certificate chain
openssl s_client -connect 192.168.142.142:443 -servername www.boomshakalaka.in \
  -CAfile ~/pKI/rootca/certs/rootCA11.crt </dev/null 2>/dev/null | grep -E "subject|issuer|Verify return code"
```

Expected: `Verify return code: 0 (ok)`

---

## Step 8: Copy Root CA to Windows

**What we do:** copy only `rootCA11.crt` to Windows. Private keys never leave the server.

Server:

```bash
# scp needs the SSH server running
sudo dnf install -y openssh-server
sudo systemctl enable --now sshd

# put the root certificate in your home folder (you own it, so no sudo needed)
cp ~/pKI/rootca/certs/rootCA11.crt ~/rootCA11.crt
```

Windows PowerShell:

```powershell
# download the root certificate from the server to Downloads
scp shubham@192.168.142.142:/home/shubham/rootCA11.crt $env:USERPROFILE\Downloads\
```

---

## Step 9: Trust Root CA on Windows

**What we do:** make Windows trust `rootCA11`, so it trusts everything rootCA11 signed.

1. `Win + R` → `certmgr.msc` → Enter
2. Right-click **Trusted Root Certification Authorities → Certificates → All Tasks → Import**
3. Select `rootCA11.crt` (file filter: All Files)
4. Place in **Trusted Root Certification Authorities** → Finish → **Yes**

Or PowerShell as Administrator:

```powershell
# add the root certificate to the Windows trusted root store
certutil -addstore -f "Root" "$env:USERPROFILE\Downloads\rootCA11.crt"
```

Firefox only (it has its own store): Settings → Privacy & Security → View Certificates → Authorities → Import `rootCA11.crt` → tick *Trust this CA to identify websites*.

---

## Step 10: Name resolution on Windows

**What we do:** tell Windows where the site is.

Option A, hosts file (PowerShell as Administrator):

```powershell
# site name = server IP
Add-Content -Path C:\Windows\System32\drivers\etc\hosts -Value "192.168.142.142    www.boomshakalaka.in"

# clear old DNS cache
ipconfig /flushdns
```

Option B, use BIND as DNS: `Win + R` → `ncpa.cpl` → adapter → Properties → IPv4 → Properties → Preferred DNS `192.168.142.142` → `ipconfig /flushdns`.

Check:

```powershell
# must reply from 192.168.142.142
ping www.boomshakalaka.in
```

---

## Step 11: Test on Windows

**What we do:** open the site and check there is no warning.

```powershell
# port 443 must be reachable: TcpTestSucceeded : True
Test-NetConnection www.boomshakalaka.in -Port 443

# must show the welcome page
# --ssl-revoke-best-effort is needed because our certificates have no revocation (CRL) address
curl.exe -v --ssl-revoke-best-effort https://www.boomshakalaka.in
```

Browser (restart it first): open `https://www.boomshakalaka.in`

Expected: padlock, no warning, certification path:

```
rootCA11
 └─ subCA11
     └─ www.boomshakalaka.in
```

---

## Common errors

| Error | Fix |
|---|---|
| `No such file or directory` (in `~/pKI`) | Run the command in the folder shown in the step |
| `command not found` for `named-checkzone`, `dig` | BIND is not installed yet: run `sudo dnf install -y bind bind-utils` first |
| `Permission denied`, `Interactive authentication required` | Put `sudo` in front of the command (Steps 6–8) |
| Verify fails (`error 18` / `error 20`) | Use `-untrusted` with the sub CA; each certificate needs a different CN |
| `ERR_CERT_AUTHORITY_INVALID` | Trust `rootCA11.crt` (Step 9); use `fullchain.crt` in `SSLCertificateFile` |
| `ERR_CERT_COMMON_NAME_INVALID` | Add the name to the SAN in `server_ext.cnf`, re-sign, rebuild `fullchain.crt`, copy it again to `/etc/pki/boomshakalaka/`, restart Apache |
| `ERR_NAME_NOT_RESOLVED` | Redo Step 10; `ipconfig /flushdns` |
| `dig` times out or is refused | Check `listen-on` and `allow-query` in `/etc/named.conf`; `sudo firewall-cmd --list-services` must show `dns` |
| Apache fails to start or cannot read the key/cert | `sudo restorecon -Rv /etc/pki/boomshakalaka`; check `sudo journalctl -u httpd` and `sudo ausearch -m avc -ts recent` |
| Connection refused | `sudo ss -tlnp \| grep 443`; `sudo firewall-cmd --permanent --add-service=https && sudo firewall-cmd --reload` |
| `scp` connection refused / timed out | `sudo dnf install -y openssh-server`; `sudo systemctl enable --now sshd`; allow `ssh` in firewalld |
| curl: `CRYPT_E_NO_REVOCATION_CHECK` | Add `--ssl-revoke-best-effort` to the curl command |
